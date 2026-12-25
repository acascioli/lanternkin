import Foundation
import SealedMessage
import Synchronization
import Testing

@testable import PorchlightKit

private let hour: TimeInterval = 3_600
private let positions = "GET /v1/positions"

/// Anna's phone, who reads Marco. The clock of the server is hours away from hers.
private final class Reader: Sendable {
    static let serverStart: Int64 = 1_000_000

    let phone = Phone()
    let server = FakeServer()
    let store: AccountStore
    let marco = Identity.create()
    private let time = Mutex<(date: Date, clock: TimeInterval)>((Date(timeIntervalSince1970: 1_018_000), 500))

    init(_ platform: Platform = .ios) throws {
        store = phone.launch()
        _ = try store.create(server: testServer, name: "Anna")
        try store.change { $0.isRegistered = true }
        try store.people.put(Person(card: PersonCard(contact: marco.contact, name: "Marco", platform: platform)!, since: .now))
    }

    var date: Date { time.withLock { $0.date } }
    func pass(_ seconds: TimeInterval) { time.withLock { $0.date += seconds; $0.clock += seconds } }
    /// Somebody changes the clock of the phone.
    func moveClock(_ seconds: TimeInterval) { time.withLock { $0.date += seconds } }
    /// The phone is switched off: its monotonic clock starts again.
    func restart() { time.withLock { $0.clock = 3 } }

    func inbox() -> Inbox {
        Inbox(accounts: store, folder: phone.folder, transport: server.transport,
              date: { [self] in date }, clock: { [self] in time.withLock { $0.clock } })
    }

    var person: Person { store.people[marco.id]! }

    func box(_ position: Position) throws -> Data {
        try PositionMessage.seal(position, from: marco, to: ready(store).identity.contact)
    }

    /// Prepares the next answers. `peer` nil: Marco is not in the list.
    func answer(now: Int64 = serverStart, me: String = "active", peer: String?) {
        let peers = peer.map { #"[{"id":"\#(marco.id.hex)",\#($0)}]"# } ?? "[]"
        server.answer(positions, .status(200, #"{"now":\#(now),"self":{"state":"\#(me)","since":1},"peers":\#(peers)}"#))
    }

    func active(_ box: Data?, receivedAt: Int64 = serverStart, since: Int64 = 1) -> String {
        #""state":"active","since":\#(since)"# + (box.map { #","box":"\#($0.base64EncodedString())","receivedAt":\#(receivedAt)"# } ?? "")
    }

    /// Reads one position of Marco, received by the server `ago` seconds before.
    func read(_ inbox: Inbox, _ position: Position, ago: Int64 = 0) async throws {
        answer(peer: active(try box(position), receivedAt: Self.serverStart - ago))
        try await inbox.refresh()
    }
}

@Suite struct InboxTests {
    /// Also when the answer to the new pairing was lost, and only the positions say that they agree again.
    @Test func agreeingAgainStartsANewTime() async throws {
        let reader = try Reader()
        let first = Date(timeIntervalSince1970: 1_000)
        try reader.store.people.put(Person(card: reader.person.card, since: first))
        let inbox = reader.inbox()
        for _ in 1...2 {
            reader.answer(peer: reader.active(nil))
            try await inbox.refresh()
            #expect(reader.person.since == first)
        }
        reader.answer(peer: nil)
        try await inbox.refresh()
        #expect(reader.person.since == first)
        reader.answer(peer: reader.active(nil))
        try await inbox.refresh()
        #expect(reader.person.since == reader.date)
    }

    @Test func positionIsReadAndKept() async throws {
        let reader = try Reader()
        let sent = position(counter: 5)
        try await reader.read(reader.inbox(), sent)
        #expect(reader.person.last == Received(position: sent, receivedAt: Reader.serverStart))
        #expect(reader.person.lastCounter == 5)
        #expect(reader.inbox().presence(of: reader.person) == .live(seen: reader.date))
    }

    /// The clocks of the two phones are never compared.
    @Test(arguments: [-5 * 3_600, 0, 5 * 3_600] as [Int64])
    func ageDoesNotDependOnTheSendersClock(error: Int64) async throws {
        let reader = try Reader()
        let inbox = reader.inbox()
        try await reader.read(inbox, position(counter: 5, fixedAt: 2_000_000 + error, sentAt: 2_000_060 + error), ago: 240)
        #expect(inbox.presence(of: reader.person) == .live(seen: reader.date - 300))
    }

    @Test func timePassesBetweenTwoReadingsAlsoWhenTheClockIsMoved() async throws {
        let reader = try Reader()
        let inbox = reader.inbox()
        try await reader.read(inbox, position(counter: 5), ago: 60)
        reader.pass(120)
        reader.moveClock(-5 * hour)
        #expect(inbox.presence(of: reader.person) == .live(seen: reader.date - 180))
    }

    @Test func ageSurvivesARestartOfThePhone() async throws {
        let reader = try Reader()
        try await reader.read(reader.inbox(), position(counter: 5), ago: 60)
        reader.pass(2 * hour)
        reader.restart()
        reader.server.isOffline = true
        let inbox = reader.inbox()
        await #expect(throws: PairingProblem.server(.unreachable)) { try await inbox.refresh() }
        #expect(inbox.presence(of: reader.person) == .live(seen: reader.date - 60 - 2 * hour))
    }

    /// The same box again, even if the server says it has just arrived, is not a new signal.
    @Test func sameBoxDoesNotBecomeYounger() async throws {
        let reader = try Reader()
        let inbox = reader.inbox()
        let sent = position(counter: 5)
        try await reader.read(inbox, sent, ago: 600)
        reader.pass(300)
        reader.answer(now: Reader.serverStart + 300, peer: reader.active(try reader.box(sent), receivedAt: Reader.serverStart + 300))
        try await inbox.refresh()
        #expect(inbox.presence(of: reader.person) == .live(seen: reader.date - 900))
        #expect(inbox.problem(with: reader.marco.id) == nil)
    }

    /// Whoever pauses withdraws the place, not the figure.
    @Test func figureOutlivesThePositionAndFollowsTheNextOne() async throws {
        let reader = try Reader()
        let inbox = reader.inbox()
        var sent = position(counter: 5)
        sent.figure = 9
        try await reader.read(inbox, sent)
        #expect(reader.person.figure == .horror)
        reader.answer(peer: #""state":"paused","since":2"#)
        try await inbox.refresh()
        #expect(reader.person.last == nil)
        #expect(reader.person.figure == .horror)
        try await reader.read(inbox, position(counter: 6))
        #expect(reader.person.figure == nil)
    }

    @Test func olderOrBrokenBoxesLeaveTheLastPosition() async throws {
        let reader = try Reader()
        let inbox = reader.inbox()
        try await reader.read(inbox, position(counter: 5))
        let before = reader.person
        try await reader.read(inbox, position(counter: 4))
        #expect(reader.person == before)
        #expect(inbox.problem(with: reader.marco.id) == nil)
        var damaged = try reader.box(position(counter: 6))
        damaged[40] ^= 1
        reader.answer(peer: reader.active(damaged))
        try await inbox.refresh()
        #expect(reader.person == before)
        #expect(inbox.problem(with: reader.marco.id) == .damaged)
        try await reader.read(inbox, position(counter: 7))
        #expect(inbox.problem(with: reader.marco.id) == nil)
        #expect(reader.person.lastCounter == 7)
    }

    @Test func pauseWithdrawsThePosition() async throws {
        let reader = try Reader()
        let inbox = reader.inbox()
        try await reader.read(inbox, position(counter: 5))
        reader.answer(peer: #""state":"paused","since":\#(Reader.serverStart - 60),"until":\#(Reader.serverStart + 600)"#)
        try await inbox.refresh()
        #expect(reader.person.last == nil)
        #expect(reader.person.lastCounter == 5)
        #expect(inbox.presence(of: reader.person) == .paused(since: reader.date - 60, until: reader.date + 600))
        reader.pass(601)
        #expect(inbox.presence(of: reader.person) == .pauseEnded(at: reader.date - 1))
        // An old box that comes back is not believed.
        try await reader.read(inbox, position(counter: 5))
        #expect(inbox.presence(of: reader.person) == .waiting)
    }

    /// The pause began and ended between two readings.
    @Test func pauseThatWasNeverSeenAlsoWithdrawsThePosition() async throws {
        let reader = try Reader()
        let inbox = reader.inbox()
        try await reader.read(inbox, position(counter: 5), ago: 600)
        reader.answer(peer: reader.active(nil, since: Reader.serverStart - 10))
        try await inbox.refresh()
        #expect(reader.person.last == nil)
    }

    /// For example after the server was restored from a copy.
    @Test func positionLostByTheServerStaysHere() async throws {
        let reader = try Reader()
        let inbox = reader.inbox()
        try await reader.read(inbox, position(counter: 5), ago: 600)
        reader.answer(peer: reader.active(nil, since: 1))
        try await inbox.refresh()
        #expect(inbox.presence(of: reader.person) == .live(seen: reader.date - 600))
    }

    @Test func agreementsBeginAndEnd() async throws {
        let reader = try Reader()
        let inbox = reader.inbox()
        reader.answer(peer: nil)
        try await inbox.refresh()
        #expect(inbox.presence(of: reader.person) == .notAgreed)
        reader.answer(peer: reader.active(nil))
        try await inbox.refresh()
        #expect(inbox.presence(of: reader.person) == .waiting)
        try await reader.read(inbox, position(counter: 5))
        reader.answer(peer: nil)
        try await inbox.refresh()
        #expect(inbox.presence(of: reader.person) == .stopped)
        #expect(reader.person.last == nil)
    }

    /// While I am paused the server hides the others: it does not mean that they stopped.
    @Test func myPauseSaysNothingAboutTheOthers() async throws {
        let reader = try Reader()
        let inbox = reader.inbox()
        try await reader.read(inbox, position(counter: 5))
        let before = reader.person
        reader.answer(me: "paused", peer: nil)
        #expect(try await inbox.refresh().state == .paused)
        #expect(reader.person == before)
    }

    @Test func missingPermissionIsNotSilence() async throws {
        let reader = try Reader()
        let inbox = reader.inbox()
        reader.answer(peer: #""state":"blocked","since":\#(Reader.serverStart - 60)"#)
        try await inbox.refresh()
        #expect(inbox.presence(of: reader.person) == .blocked(since: reader.date - 60))
    }

    @Test func theReadingAskedLastWins() async throws {
        let reader = try Reader()
        let inbox = reader.inbox()
        let slow = try reader.box(position(counter: 5))
        let (started, start) = AsyncStream<Void>.makeStream()
        let (finish, end) = AsyncStream<Void>.makeStream()
        reader.answer(peer: reader.active(slow))
        reader.server.whileTravelling { _ in
            start.yield()
            for await _ in finish { break }
        }
        let first = Task { try await inbox.refresh() }
        for await _ in started { break }
        reader.server.whileTravelling(nil)
        reader.pass(10)
        reader.answer(now: Reader.serverStart + 10, peer: #""state":"paused","since":\#(Reader.serverStart + 5)"#)
        try await inbox.refresh()
        reader.answer(peer: reader.active(slow))
        end.yield()
        _ = try await first.value
        #expect(inbox.presence(of: reader.person) == .paused(since: reader.date - 5, until: nil))
    }

    /// Never "now": without the time of the server nobody knows how old it is.
    @Test func withoutTheTimeOfTheServerTheAgeIsUnknown() async throws {
        let reader = try Reader()
        try await reader.read(reader.inbox(), position(counter: 5))
        try FileManager.default.removeItem(at: reader.phone.folder.appending(path: "server-time.json"))
        #expect(reader.inbox().presence(of: reader.person) == .undated)
    }

    @Test func clockMovedBackBetweenLaunchesMakesTheAgeUnknown() async throws {
        let reader = try Reader()
        try await reader.read(reader.inbox(), position(counter: 5))
        reader.restart()
        // iOS corrects the clock by a few seconds now and then.
        reader.moveClock(-20)
        #expect(reader.inbox().presence(of: reader.person).isLive)
        reader.moveClock(-hour)
        #expect(reader.inbox().presence(of: reader.person) == .undated)
    }

    /// Sealed by somebody we know does not mean sensible.
    @Test(arguments: [(Int64.min, Int64.max), (.max, .min), (.min, .min), (.max, .max), (0, .max)])
    func impossibleTimesDoNotStopTheApp(fixedAt: Int64, sentAt: Int64) async throws {
        let reader = try Reader()
        let inbox = reader.inbox()
        try await reader.read(inbox, position(counter: 5, fixedAt: fixedAt, sentAt: sentAt), ago: 10)
        let status = PersonStatus(inbox.presence(of: reader.person), reader.person.last, .italian, now: reader.date)
        #expect(!status.sentence.isEmpty)
    }

    /// Measured after it was sent: a wrong clock must not make it look newer.
    @Test func aPositionFromTheFutureIsNotNewer() async throws {
        let reader = try Reader()
        let inbox = reader.inbox()
        try await reader.read(inbox, position(counter: 5, fixedAt: 90_000, sentAt: 100, isMoving: true), ago: 1_800)
        #expect(inbox.presence(of: reader.person) == .silent(seen: reader.date - 1_800))
    }

    @Test func impossibleTimesOfTheServerDoNotStopTheApp() async throws {
        let reader = try Reader()
        let inbox = reader.inbox()
        for (now, peer) in [
            (Int64.max, #""state":"paused","since":\#(Int64.min),"until":\#(Int64.max)"#),
            (Int64.min, #""state":"paused","since":\#(Int64.max),"until":\#(Int64.max)"#),
            (Int64.min, #""state":"blocked","since":\#(Int64.max)"#),
        ] {
            reader.answer(now: now, peer: peer)
            try await inbox.refresh()
            #expect(!PersonStatus(inbox.presence(of: reader.person), nil, .italian, now: reader.date).sentence.isEmpty)
        }
    }

    @Test func unknownTokenAsksForANewInvite() async throws {
        let reader = try Reader()
        reader.server.answer(positions, .problem(401, "unauthorized"))
        await #expect(throws: PairingProblem.notRegistered) { try await reader.inbox().refresh() }
        #expect(try ready(reader.store).isRegistered == false)
    }

    // MARK: Silence

    static let limits: [(Platform, Bool, Int64)] = [
        (.ios, true, 1_800), (.android, true, 1_800), (.ios, false, 43_200), (.android, false, 7_200),
    ]

    @Test(arguments: limits)
    func silenceBeginsAtItsLimit(platform: Platform, isMoving: Bool, limit: Int64) async throws {
        let reader = try Reader(platform)
        let inbox = reader.inbox()
        try await reader.read(inbox, position(counter: 5, isMoving: isMoving), ago: limit - 1)
        #expect(inbox.presence(of: reader.person) == .live(seen: reader.date - TimeInterval(limit - 1)))
        reader.pass(1)
        #expect(inbox.presence(of: reader.person) == .silent(seen: reader.date - TimeInterval(limit)))
    }
}

@Suite struct WordingTests {
    private var rome: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Rome")!
        return calendar
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        rome.date(from: DateComponents(year: 2027, month: 1, day: day, hour: hour, minute: minute))!
    }

    private func status(_ presence: Presence, moving: Bool = false, battery: UInt8? = 62) -> PersonStatus {
        var sent = position(counter: 1, isMoving: moving)
        sent.battery = battery
        sent.accuracyM = 143
        return PersonStatus(presence, Received(position: sent, receivedAt: 0), .italian, now: date(12, 14, 32), calendar: rome)
    }

    @Test func live() {
        let moving = status(.live(seen: date(12, 14, 31)), moving: true)
        #expect([moving.title, moving.time, moving.sentence] == ["In movimento", "1 min fa", "In movimento, 1 minuto fa"])
        #expect(moving.facts == [
            .init(label: "Posizione delle", value: "14:31"), .init(label: "Può trovarsi entro", value: "150 m"),
            .init(label: "Batteria", value: "62%"),
        ])
        #expect(status(.live(seen: date(12, 14, 32)), moving: true).time == "adesso")
        let still = status(.live(seen: date(12, 14, 5)))
        #expect([still.title, still.time, still.sentence] == ["In sosta", "14:05", "In sosta, segnale delle 14:05"])
        #expect(status(.live(seen: date(12, 1, 5))).sentence == "In sosta, segnale dell'1:05")
        #expect(status(.live(seen: date(8, 22, 10))).sentence == "In sosta, segnale dell'8 gennaio")
        #expect(status(.live(seen: date(9, 22, 10))).sentence == "In sosta, segnale del 9 gennaio")
        #expect(status(.live(seen: date(11, 22, 10))).time == "ieri alle 22:10")
        #expect(status(.live(seen: date(11, 22, 10))).facts[0] == .init(label: "Posizione di", value: "ieri alle 22:10"))
    }

    /// Everything is in the past tense: it no longer says where they are.
    @Test func silent() {
        let night = status(.silent(seen: date(12, 1, 50)), battery: nil)
        #expect([night.title, night.time, night.sentence] == ["Nessun segnale recente", "dall'1:50", "Nessun segnale dall'1:50"])
        #expect(night.facts == [
            .init(label: "Ultimo segnale", value: "1:50"), .init(label: "In quel momento era entro", value: "150 m"),
        ])
        #expect(status(.silent(seen: date(11, 22, 10))).time == "dalle 22:10 di ieri")
        #expect(status(.silent(seen: date(11, 22, 10))).facts.last?.label == "Batteria in quel momento")
        #expect(status(.silent(seen: date(8, 22, 10))).time == "dall'8 gennaio")
        #expect(status(.silent(seen: date(9, 22, 10))).time == "dal 9 gennaio")
    }

    @Test func pauses() {
        let since = date(12, 13)
        #expect(status(.paused(since: since, until: date(12, 15, 32))).time == "fino alle 15:32")
        #expect(status(.paused(since: since, until: date(13, 8))).sentence == "In pausa dalle 13:00, fino a domani alle 8:00")
        #expect(status(.paused(since: since, until: nil)).time == "dalle 13:00")
        #expect(status(.paused(since: since, until: date(20, 8))).time == "fino al 20 gennaio")
        #expect(status(.pauseEnded(at: since)).sentence == "Pausa finita alle 13:00, la posizione non è ancora arrivata")
        #expect(status(.pauseEnded(at: since)).facts.isEmpty)
    }

    @Test func unknownAgeIsSaid() {
        let unknown = status(.undated)
        #expect([unknown.title, unknown.time] == ["Ultimo segnale: ora sconosciuta", ""])
        #expect(unknown.sentence == "Per sapere a quando risale l'ultimo segnale serve la connessione")
        #expect(unknown.facts.isEmpty)
    }

    @Test func distancesAreNeverRoundedDown() {
        let expected: [(UInt32, String)] = [
            (0, "10 m"), (80, "80 m"), (81, "90 m"), (995, "1 km"), (1_000, "1 km"), (1_401, "1,5 km"), (12_000, "12 km"),
        ]
        for (metres, text) in expected { #expect(Wording.distance(metres, .italian) == text) }
    }
}
