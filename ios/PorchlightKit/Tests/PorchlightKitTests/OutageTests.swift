import EngineCore
import Foundation
import SealedMessage
import Testing

@testable import PorchlightKit

private let start = Date(timeIntervalSince1970: 50_000)
private let hour: TimeInterval = 3_600

@Suite struct OutageTests {
    private let phone = Phone()
    private func watch() -> OutageWatch { OutageWatch(folder: phone.folder) }

    @Test func sixHoursOfFailuresAreTold() {
        #expect(watch().failed(now: start) == nil)
        #expect(watch().failed(now: start + hour) == nil)
        #expect(watch().failed(now: start + 6 * hour - 1) == nil)
        #expect(watch().failed(now: start + 6 * hour) == start)
    }

    /// Two attempts far apart may both have met a bad network.
    @Test func twoFailuresAreNotEnough() {
        #expect(watch().failed(now: start) == nil)
        #expect(watch().failed(now: start + 9 * hour) == nil)
        #expect(watch().failed(now: start + 10 * hour) == start)
    }

    /// The app is open in the morning and in the evening, each time with a bad network.
    @Test func aMorningAndAnEveningAreNotEnough() {
        for second in 0..<20 { _ = watch().failed(now: start + Double(second) * 15) }
        for second in 0..<20 { #expect(watch().failed(now: start + 9 * hour + Double(second) * 15) == nil) }
        #expect(watch().failed(now: start + 9.5 * hour) == start)
    }

    @Test func itIsRepeatedUntilItHasBeenShownAndThenNoMore() {
        for step in 0..<3 { _ = watch().failed(now: start + Double(step) * 3 * hour) }
        #expect(watch().failed(now: start + 7 * hour) == start)
        watch().told()
        #expect(watch().failed(now: start + 20 * hour) == nil)
    }

    @Test func anAnswerEndsItAndTheNextOneIsNew() {
        for step in 0..<3 { _ = watch().failed(now: start + Double(step) * 3 * hour) }
        watch().told()
        watch().worked()
        #expect(watch().failed(now: start + 7 * hour) == nil)
        #expect(watch().failed(now: start + 10 * hour) == nil)
        #expect(watch().failed(now: start + 13 * hour) == start + 7 * hour)
    }

    @Test func aClockMovedBackStartsAgain() {
        _ = watch().failed(now: start)
        #expect(watch().failed(now: start - 24 * hour) == nil)
        #expect(watch().failed(now: start - 21 * hour) == nil)
        #expect(watch().failed(now: start - 18 * hour) == start - 24 * hour)
    }

    @Test(arguments: [(ServerError.unreachable, true), (.broken, true), (.unauthorized, false), (.refused("bad_request"), false)])
    func onlyAServerThatDoesNotAnswerIsStopped(error: ServerError, expected: Bool) {
        #expect(error.meansStopped == expected)
    }
}

@Suite struct LockRuleTests {
    @Test func aMinuteAwayAsksAgain() {
        #expect(LockRule.mustAsk(leftAt: nil, now: 1_000))
        #expect(!LockRule.mustAsk(leftAt: 1_000, now: 1_059))
        #expect(LockRule.mustAsk(leftAt: 1_000, now: 1_060))
    }
}

@Suite struct ErasingTests {
    private let phone = Phone()
    private let server = FakeServer()

    private func registered() throws -> AccountStore {
        let store = phone.launch()
        _ = try store.create(server: testServer, name: "Anna")
        try store.change { $0.isRegistered = true }
        try store.people.put(Person(card: somebody(), since: .now))
        return store
    }

    @Test func anErasedPhoneIsEmptyAtOnceAndTheServerIsTold() async throws {
        let store = try registered()
        let token = try ready(store).token
        try store.retire()
        #expect(store.people.all.isEmpty)
        guard case .new = store.load() else { Issue.record("still here"); return }
        let pairing = Pairing(accounts: store, transport: server.transport)
        #expect(pairing.hasPrevious)
        await pairing.deletePrevious()
        #expect(server.calls == ["DELETE /v1/devices/me"])
        #expect(server.requests[0].token == "Bearer \(token.hex)")
        #expect(!pairing.hasPrevious)
    }

    @Test func aServerThatDoesNotAnswerIsToldLater() async throws {
        let store = try registered()
        try store.retire()
        server.isOffline = true
        let pairing = Pairing(accounts: store, transport: server.transport)
        await pairing.deletePrevious()
        #expect(pairing.hasPrevious)
        server.isOffline = false
        // The process may be another one.
        await Pairing(accounts: phone.launch(), transport: server.transport).deletePrevious()
        #expect(!pairing.hasPrevious)
    }

    /// Erased twice with the first server silent: neither may be forgotten.
    @Test func everyErasedPhoneIsDeletedFromItsServer() async throws {
        let store = try registered()
        let first = try ready(store)
        try store.retire()
        _ = try store.create(server: testServer, name: "Anna")
        try store.change { $0.isRegistered = true }
        let second = try ready(store)
        try store.retire()
        let pairing = Pairing(accounts: store, transport: server.transport)
        await pairing.deletePrevious()
        #expect(server.requests.map(\.token) == [first, second].map { "Bearer \($0.token.hex)" })
        #expect(!pairing.hasPrevious)
    }

    @Test func onlyTheDeletedPhoneIsForgotten() throws {
        let store = try registered()
        let first = try ready(store)
        try store.retire()
        _ = try store.create(server: testServer, name: "Anna")
        try store.change { $0.isRegistered = true }
        let second = try ready(store)
        try store.retire()
        store.forgetPrevious(first.identity.id)
        #expect(store.previous.map(\.identity.id) == [second.identity.id])
    }

    /// Up to version 0.2 there was room for one, without a list around it.
    @Test func thePhoneLeftByAnEarlierVersionIsStillDeleted() async throws {
        let store = try registered()
        let old = try ready(store)
        try phone.previous.write(JSONEncoder().encode(old))
        #expect(store.previous.map(\.identity.id) == [old.identity.id])
    }

    @Test func aPhoneTheServerNeverKnewLeavesNothing() throws {
        let store = phone.launch()
        _ = try store.create(server: testServer, name: "Anna")
        try store.retire()
        #expect(!Pairing(accounts: store, transport: server.transport).hasPrevious)
    }

    /// Otherwise a pause of before would be taken as already told to the server.
    @Test func whatTheServerWasToldIsForgottenToo() async throws {
        let store = try registered()
        let pause = PauseStore(folder: phone.folder)
        let sharing = Sharing(accounts: store, pause: pause, folder: phone.folder, transport: server.transport, clock: { 0 })
        _ = try await sharing.startPause(until: .distantFuture)
        try store.retire()
        await sharing.forget()
        _ = try await sharing.endPause()
        _ = try store.create(server: testServer, name: "Anna")
        try store.change { $0.isRegistered = true }
        server.forget()
        _ = try await sharing.startPause(until: .distantFuture)
        #expect(server.calls == ["PUT /v1/status"])
    }

    @Test func theCodeIsTheOneOfTheServer() throws {
        let id = Identity.create().id
        #expect(id.code == String(id.hex.prefix(8)))
    }
}
