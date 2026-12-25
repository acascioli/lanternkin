import EngineCore
import Foundation
import SealedMessage
import Synchronization
import Testing

@testable import PorchlightKit

private let minute: TimeInterval = 60

/// A registered phone with one person, and clocks moved by hand.
private final class Setup: Sendable {
    let phone = Phone()
    let server = FakeServer()
    let store: AccountStore
    let pause: PauseStore
    let marco: Identity
    let reports = Mutex<[SendReport]>([])
    private let time = Mutex<(date: Date, clock: TimeInterval)>((Date(timeIntervalSince1970: 10_000), 0))

    init(people: Bool = true) throws {
        store = phone.launch()
        pause = PauseStore(folder: phone.folder)
        marco = .create()
        _ = try store.create(server: testServer, name: "Anna")
        try store.change { $0.isRegistered = true }
        if people {
            try store.people.put(Person(card: PersonCard(contact: marco.contact, name: "Marco", platform: .ios)!, since: .now))
        }
    }

    func advance(_ seconds: TimeInterval) { time.withLock { $0.date += seconds; $0.clock += seconds } }
    var date: Date { time.withLock { $0.date } }

    func sharing(allowed: Bool = true) -> Sharing {
        Sharing(
            accounts: store, pause: pause, folder: phone.folder, allowed: allowed, transport: server.transport,
            date: { [self] in date }, clock: { [self] in time.withLock { $0.clock } },
            report: { [self] report in reports.withLock { $0.append(report) } }
        )
    }

    func fix(_ lat: Double = 45.1234567, accuracy: Double = 12.2) -> Fix {
        Fix(lat: lat, lon: -9.7654321, accuracyM: accuracy, at: date - 5)
    }

    /// What Marco would read in the positions sent so far.
    func read() throws -> [Position] {
        let me = try ready(store).identity.contact
        return try server.requests.filter { $0.call == "PUT /v1/positions" }.map { request in
            let item = try #require((request.json["positions"] as? [[String: String]])?.first)
            #expect(item["to"] == marco.id.hex)
            return try PositionMessage.open(#require(Data(base64Encoded: item["box"]!)), from: me, to: marco, after: -1)
        }
    }

    var orders: [Int64] { server.requests.compactMap { ($0.json["order"] as? NSNumber)?.int64Value } }
    var states: [String] { server.requests.compactMap { $0.json["state"] as? String } }
}

private let positions = "PUT /v1/positions", status = "PUT /v1/status"

@Suite struct SendingTests {
    @Test func aPositionReachesThePeopleSealed() async throws {
        let setup = try Setup()
        #expect(await setup.sharing().submit(setup.fix(), .departure, isMoving: true, battery: 64))
        let sent = try #require(try setup.read().first)
        #expect(sent == Position(
            isMoving: true, battery: 64, counter: setup.orders[0], fixedAt: 9_995, sentAt: 10_000,
            latE7: 451_234_567, lonE7: -97_654_321, accuracyM: 13
        ))
        #expect(!setup.server.requests[0].body.contains("45.1"))
    }

    @Test func myFigureTravelsWithThePosition() async throws {
        let setup = try Setup()
        let sharing = setup.sharing()
        for figure in [Figure.dragon, nil] {
            try setup.store.change { $0.figure = figure }
            _ = await sharing.submit(setup.fix(), .arrival, isMoving: false, battery: nil)
        }
        #expect(try setup.read().map(\.figure) == [4, nil])
    }

    /// At home a new position could take hours. The old one goes again, with its own age.
    @Test func newFigureTravelsWithTheLastPosition() async throws {
        let setup = try Setup()
        let sharing = setup.sharing()
        #expect(await sharing.sendAgain() == false)
        #expect(setup.server.calls.isEmpty)
        _ = await sharing.submit(setup.fix(), .arrival, isMoving: false, battery: 50)
        setup.advance(3_600)
        try setup.store.change { $0.figure = .mech }
        #expect(await sharing.sendAgain())
        let sent = try setup.read()
        #expect(sent.map(\.figure) == [nil, 6])
        #expect(sent.map(\.fixedAt) == [9_995, 9_995])
        #expect(sent.map(\.sentAt) == [10_000, 13_600])
        #expect(sent[1].counter > sent[0].counter)
    }

    /// The message on its way was sealed before the last choice.
    @Test func figureChosenWhileAMessageTravelsIsSentToo() async throws {
        let setup = try Setup()
        let sharing = setup.sharing()
        _ = await sharing.submit(setup.fix(), .arrival, isMoving: false, battery: 50)
        try setup.store.change { $0.figure = .mech }
        let (travelling, started) = AsyncStream.makeStream(of: Void.self)
        let (arrival, arrive) = AsyncStream.makeStream(of: Void.self)
        setup.server.whileTravelling { _ in
            started.yield()
            for await _ in arrival { break }
        }
        let first = Task { await sharing.sendAgain() }
        for await _ in travelling { break }
        setup.server.whileTravelling(nil)
        try setup.store.change { $0.figure = .dragon }
        let second = Task { await sharing.sendAgain() }
        try await Task.sleep(for: .milliseconds(100))
        arrive.yield()
        _ = await (first.value, second.value)
        #expect(try setup.read().map(\.figure) == [nil, 6, 4])
    }

    @Test func whatGoesAgainWaitsForTheNetwork() async throws {
        let setup = try Setup()
        let sharing = setup.sharing()
        _ = await sharing.submit(setup.fix(), .arrival, isMoving: false, battery: 50)
        try setup.store.change { $0.figure = .mech }
        setup.server.isOffline = true
        // There is something to send, so nobody has to look for a new position.
        #expect(await sharing.sendAgain())
        setup.server.isOffline = false
        #expect(await sharing.retry(now: true))
        #expect(try setup.read().last?.figure == 6)
    }

    @Test func aPauseLeavesNothingToSendAgain() async throws {
        let setup = try Setup()
        let sharing = setup.sharing()
        _ = await sharing.submit(setup.fix(), .arrival, isMoving: false, battery: 50)
        try await sharing.startPause(until: .distantFuture)
        #expect(await sharing.sendAgain() == false)
        #expect(try setup.read().count == 1)
    }

    @Test func nobodyToTellMeansNoRequest() async throws {
        let setup = try Setup(people: false)
        #expect(await setup.sharing().submit(setup.fix(), .start, isMoving: false, battery: nil))
        #expect(setup.server.calls.isEmpty)
    }

    @Test func unregisteredPhoneSendsNothing() async throws {
        let setup = try Setup()
        try setup.store.change { $0.isRegistered = false }
        let sharing = setup.sharing()
        #expect(await sharing.submit(setup.fix(), .start, isMoving: false, battery: nil) == false)
        #expect(await sharing.status.problem == .notRegistered)
        #expect(setup.server.calls.isEmpty)
    }

    @Test func onlyTheLatestPositionWaits() async throws {
        let setup = try Setup()
        let sharing = setup.sharing()
        setup.server.isOffline = true
        for lat in [1.0, 2, 3] { #expect(await sharing.submit(setup.fix(lat), .moving, isMoving: true, battery: 1) == false) }
        #expect(await sharing.status.problem == .server(.unreachable))
        setup.server.isOffline = false
        #expect(await sharing.retry(now: true))
        #expect(await sharing.retry(now: true))
        #expect(try setup.read().map(\.latE7) == [30_000_000])
        #expect(await sharing.status.problem == nil)
    }

    @Test func waitsGrowAfterEachFailure() async throws {
        let setup = try Setup()
        let sharing = setup.sharing()
        setup.server.answer(positions, .status(502, ""))
        _ = await sharing.submit(setup.fix(), .moving, isMoving: true, battery: 1)
        for (wait, tries) in [(29.0, 1), (1, 2), (59, 2), (1, 3), (119, 3), (1, 4), (240, 5), (480, 6), (899, 6), (1, 7), (900, 8)] {
            setup.advance(wait)
            _ = await sharing.retry()
            #expect(setup.server.calls.count == tries, "after \(wait)")
        }
    }

    @Test func waitsStartAgainAfterASuccess() async throws {
        let setup = try Setup()
        let sharing = setup.sharing()
        for _ in 0..<2 {
            setup.server.isOffline = true
            _ = await sharing.submit(setup.fix(), .moving, isMoving: true, battery: 1)
            setup.server.isOffline = false
            setup.advance(29)
            #expect(await sharing.retry() == false)
            setup.advance(1)
            #expect(await sharing.retry())
        }
    }

    /// The clock was moved back after the position was taken.
    @Test func positionIsNeverTakenAfterItIsSent() async throws {
        let setup = try Setup()
        let sharing = setup.sharing()
        let fix = Fix(lat: 45, lon: 9, accuracyM: 10, at: setup.date + 3_600)
        _ = await sharing.submit(fix, .moving, isMoving: true, battery: 1)
        #expect(try setup.read()[0].fixedAt == 10_000)
    }

    @Test func refusedPositionIsNotRepeated() async throws {
        let setup = try Setup()
        let sharing = setup.sharing()
        setup.server.answer(positions, .problem(400, "bad_request"))
        _ = await sharing.submit(setup.fix(), .moving, isMoving: true, battery: 1)
        _ = await sharing.retry(now: true)
        #expect(setup.server.calls.count == 1)
    }

    @Test func outOfOrderJumpsAheadAndTriesAgain() async throws {
        let setup = try Setup()
        setup.server.answer(positions, .status(409, #"{"error":"out_of_order","last":5000000}"#), .status(200, #"{"notShared":[]}"#))
        #expect(await setup.sharing().submit(setup.fix(), .moving, isMoving: true, battery: 1))
        #expect(setup.orders.count == 2)
        #expect(setup.orders[1] > 5_000_000)
        #expect(try setup.read()[1].counter == setup.orders[1])
    }

    /// A server that always says no must not be asked for ever.
    @Test(arguments: [#"{"error":"out_of_order","last":5}"#, #"{"error":"not_active"}"#])
    func correctionsComeToAnEnd(problem: String) async throws {
        let setup = try Setup()
        setup.server.answer(positions, .status(409, problem))
        setup.server.answer(status, .ok)
        #expect(await setup.sharing().submit(setup.fix(), .moving, isMoving: true, battery: 1) == false)
        #expect(setup.server.calls.count < 10)
    }

    @Test func notActiveDeclaresAndThenSends() async throws {
        let setup = try Setup()
        setup.server.answer(positions, .problem(409, "not_active"), .status(200, #"{"notShared":[]}"#))
        #expect(await setup.sharing().submit(setup.fix(), .moving, isMoving: true, battery: 1))
        #expect(setup.server.calls == [positions, status, positions])
        #expect(setup.states == ["active"])
    }

    @Test func notSharedIsShownAndNotConfirmed() async throws {
        let setup = try Setup()
        setup.server.answer(positions, .status(200, #"{"notShared":["\#(setup.marco.id.hex)"]}"#))
        let sharing = setup.sharing()
        _ = await sharing.submit(setup.fix(), .moving, isMoving: true, battery: 1)
        #expect(await sharing.status.notShared == [setup.marco.id])
        #expect(setup.server.calls == [positions])
    }

    /// They read my code after I read theirs: at home, nothing else would send for hours.
    @Test func whoAgreesLaterReceivesTheLastPosition() async throws {
        let setup = try Setup()
        setup.server.answer(positions, .status(200, #"{"notShared":["\#(setup.marco.id.hex)"]}"#), .status(200, #"{"notShared":[]}"#))
        let sharing = setup.sharing()
        _ = await sharing.submit(setup.fix(), .start, isMoving: false, battery: 1)
        await sharing.agreed([])
        #expect(setup.server.calls == [positions])
        setup.advance(600)
        await sharing.agreed([setup.marco.id])
        #expect(try setup.read().map(\.fixedAt) == [9_995, 9_995])
        #expect(await sharing.status.notShared == [])
        await sharing.agreed([setup.marco.id])
        #expect(setup.server.calls == [positions, positions])
    }

    @Test(arguments: [true, false])
    func positionsFromBeforeAPauseAreNeverSentAgain(agreesDuringIt: Bool) async throws {
        let setup = try Setup()
        setup.server.answer(positions, .status(200, #"{"notShared":["\#(setup.marco.id.hex)"]}"#))
        let sharing = setup.sharing()
        _ = await sharing.submit(setup.fix(), .start, isMoving: false, battery: 1)
        _ = try await sharing.startPause(until: setup.date + 60)
        if agreesDuringIt { await sharing.agreed([setup.marco.id]) }
        _ = try await sharing.endPause()
        await sharing.agreed([setup.marco.id])
        #expect(setup.server.calls == [positions, status, status])
    }

    @Test func unknownTokenAsksForANewInvite() async throws {
        let setup = try Setup()
        setup.server.answer(positions, .problem(401, "unauthorized"))
        let sharing = setup.sharing()
        _ = await sharing.submit(setup.fix(), .moving, isMoving: true, battery: 1)
        #expect(await sharing.status.problem == .notRegistered)
        #expect(try ready(setup.store).isRegistered == false)
    }

    @Test func lastSendIsRememberedAcrossLaunches() async throws {
        let setup = try Setup()
        _ = await setup.sharing().submit(setup.fix(), .arrival, isMoving: false, battery: 1)
        let status = await setup.sharing().status
        #expect(status.lastSentAt == setup.date)
        #expect(status.lastReason == .arrival)
    }

    @Test func everyRequestIsReported() async throws {
        let setup = try Setup()
        setup.server.isOffline = true
        _ = await setup.sharing().submit(setup.fix(), .arrival, isMoving: false, battery: 1)
        #expect(setup.reports.withLock { $0.map(\.kind) } == [.position(.arrival)])
        #expect(setup.reports.withLock { $0.map(\.error) } == [.unreachable])
    }
}

@Suite struct PauseTests {
    @Test func pausedPhoneSendsNothing() async throws {
        let setup = try Setup()
        let sharing = setup.sharing()
        #expect(try await sharing.startPause(until: setup.date + 600))
        #expect(await sharing.submit(setup.fix(), .moving, isMoving: true, battery: 1))
        #expect(setup.server.calls == [status])
        #expect(setup.server.requests[0].json["seconds"] as? Int == 600)
        #expect(await sharing.status.state == .paused)
        #expect(await sharing.status.pausedUntil == setup.date + 600)
    }

    @Test func pauseWithoutEndHasNoSeconds() async throws {
        let setup = try Setup()
        try await setup.sharing().startPause(until: .distantFuture)
        #expect(setup.states == ["paused"])
        #expect(setup.server.requests[0].json["seconds"] == nil)
    }

    @Test func pauseDropsWhatWasWaiting() async throws {
        let setup = try Setup()
        let sharing = setup.sharing()
        setup.server.isOffline = true
        _ = await sharing.submit(setup.fix(), .moving, isMoving: true, battery: 1)
        setup.server.isOffline = false
        try await sharing.startPause(until: setup.date + 600)
        try await sharing.endPause()
        #expect(setup.server.calls == [status, status])
        #expect(setup.states == ["paused", "active"])
    }

    @Test func pauseWithoutNetworkStopsSendingAndWarns() async throws {
        let setup = try Setup()
        let sharing = setup.sharing()
        _ = await sharing.submit(setup.fix(), .moving, isMoving: true, battery: 1)
        setup.server.forget()
        setup.server.isOffline = true
        #expect(try await sharing.startPause(until: setup.date + 600) == false)
        #expect(await sharing.status.mayStillBeVisible)

        // The app is closed, and starts again a minute later with the network back.
        setup.advance(minute)
        setup.server.isOffline = false
        let again = setup.sharing()
        #expect(await again.status.mayStillBeVisible)
        _ = await again.submit(setup.fix(), .moving, isMoving: true, battery: 1)
        #expect(setup.server.calls == [status])
        #expect(setup.server.requests[0].json["seconds"] as? Int == 540)
        #expect(await again.status.mayStillBeVisible == false)
    }

    /// The server has it, even if its answer never came back.
    @Test func firstPositionWithoutAnswerMayBeVisible() async throws {
        let setup = try Setup()
        let sharing = setup.sharing()
        setup.server.answer(positions, .lost)
        _ = await sharing.submit(setup.fix(), .start, isMoving: false, battery: 1)
        #expect(await sharing.status.lastSentAt == nil)
        setup.server.isOffline = true
        try await sharing.startPause(until: setup.date + 600)
        #expect(await sharing.status.mayStillBeVisible)
        #expect(await setup.sharing().status.mayStillBeVisible)
    }

    /// Version 0.8 did not write whether it had tried: its file must still be read.
    @Test func theFileOfAnEarlierVersionIsRead() async throws {
        let setup = try Setup()
        let sentAt = Date(timeIntervalSince1970: 9_000)
        let file = #"{"lastSentAt":\#(sentAt.timeIntervalSinceReferenceDate),"lastReason":"arrival"}"#
        try Data(file.utf8).write(to: setup.phone.folder.appending(path: "sharing.json"))
        #expect(await setup.sharing().status.lastSentAt == sentAt)
    }

    @Test func nothingIsVisibleBeforeTheFirstPosition() async throws {
        let setup = try Setup()
        let sharing = setup.sharing()
        setup.server.isOffline = true
        try await sharing.startPause(until: setup.date + 600)
        #expect(await sharing.status.mayStillBeVisible == false)
    }

    @Test func pauseInterruptsTheSendInProgress() async throws {
        let setup = try Setup()
        let sharing = setup.sharing()
        let (travelling, started) = AsyncStream<Void>.makeStream()
        setup.server.whileTravelling { request in
            guard request.call == positions else { return }
            started.yield()
            try? await Task.sleep(for: .seconds(30))
        }
        let send = Task { await sharing.submit(setup.fix(), .moving, isMoving: true, battery: 1) }
        for await _ in travelling { break }
        let clock = ContinuousClock(), before = clock.now
        #expect(try await sharing.startPause(until: setup.date + 600))
        #expect(clock.now - before < .seconds(5))
        _ = await send.value
        // The old one may still arrive, but with a lower number.
        #expect(setup.states == ["paused"])
        #expect(setup.orders.last == setup.orders.max())
        #expect(setup.server.calls.last == status)
    }

    @Test func expiredPauseDeclaresAndSends() async throws {
        let setup = try Setup()
        let sharing = setup.sharing()
        try await sharing.startPause(until: setup.date + 600)
        setup.advance(601)
        #expect(await sharing.status.state == .active)
        _ = await setup.sharing().submit(setup.fix(), .start, isMoving: false, battery: 1)
        #expect(setup.server.calls == [status, status, positions])
        #expect(setup.states == ["paused", "active"])
    }

    @Test func changingTheLengthDeclaresAgain() async throws {
        let setup = try Setup()
        let sharing = setup.sharing()
        try await sharing.startPause(until: setup.date + 600)
        try await sharing.startPause(until: setup.date + 60)
        #expect(setup.server.requests.map { $0.json["seconds"] as? Int } == [600, 60])
    }

    @Test func pauseAlreadyDeclaredIsNotRepeatedAtEveryLaunch() async throws {
        let setup = try Setup()
        try await setup.sharing().startPause(until: setup.date + 600)
        #expect(await setup.sharing().retry())
        #expect(setup.server.calls.count == 1)
    }

    @Test func missingPermissionIsDeclared() async throws {
        let setup = try Setup()
        let sharing = setup.sharing()
        await sharing.setAllowed(false)
        _ = await sharing.submit(setup.fix(), .moving, isMoving: true, battery: 1)
        await sharing.setAllowed(true)
        #expect(setup.states == ["blocked", "active"])
        #expect(setup.server.calls == [status, status])
    }

    @Test func pauseCountsMoreThanTheMissingPermission() async throws {
        let setup = try Setup()
        let sharing = setup.sharing(allowed: false)
        try await sharing.startPause(until: setup.date + 600)
        #expect(await sharing.status.state == .paused)
        try await sharing.endPause()
        #expect(setup.states == ["paused", "blocked"])
    }

    @Test func pauseThatCannotBeStoredIsAnError() async throws {
        let setup = try Setup()
        let sharing = setup.sharing()
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: setup.phone.folder.path)
        await #expect(throws: (any Error).self) { try await sharing.startPause(until: setup.date + 600) }
        #expect(setup.server.calls.isEmpty)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: setup.phone.folder.path)
    }

    @Test func thePhoneIsRightAboutItself() async throws {
        let setup = try Setup()
        let sharing = setup.sharing()
        await sharing.serverBelieves(.init(state: .active, since: 0, until: nil))
        #expect(setup.server.calls.isEmpty)
        await sharing.serverBelieves(.init(state: .paused, since: 0, until: nil))
        #expect(setup.states == ["active"])
        try await sharing.startPause(until: setup.date + 600)
        await sharing.serverBelieves(.init(state: .paused, since: 0, until: nil))
        #expect(setup.states == ["active", "paused"])
        await sharing.serverBelieves(.init(state: .active, since: 0, until: nil))
        #expect(setup.states == ["active", "paused", "paused"])
    }
}

@Suite struct PauseLengthTests {
    private var rome: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Rome")!
        return calendar
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0, month: Int = 6) -> Date {
        rome.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    @Test func tomorrowBeginsAtEight() {
        #expect(PauseLength.untilTomorrow.end(from: date(10, 14, 30), calendar: rome) == date(11, 8))
        #expect(PauseLength.untilTomorrow.end(from: date(10, 23, 59), calendar: rome) == date(11, 8))
    }

    @Test func afterMidnightItIsStillTheSameNight() {
        #expect(PauseLength.untilTomorrow.end(from: date(11, 1), calendar: rome) == date(11, 8))
        #expect(PauseLength.untilTomorrow.end(from: date(11, 7), calendar: rome) == date(12, 8))
    }

    /// The clocks change in the night of 25 October 2026.
    @Test func tomorrowFollowsTheClocks() {
        let evening = date(24, 20, month: 10)
        let end = PauseLength.untilTomorrow.end(from: evening, calendar: rome)
        #expect(end == date(25, 8, month: 10))
        #expect(end.timeIntervalSince(evening) == 13 * 3_600)
    }

    @Test func otherLengths() {
        #expect(PauseLength.hour.end(from: date(10, 14)) == date(10, 15))
        #expect(PauseLength.untilResumed.end(from: date(10, 14)) == .distantFuture)
    }
}
