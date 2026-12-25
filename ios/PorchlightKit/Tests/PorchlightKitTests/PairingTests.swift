import Foundation
import SealedMessage
import Testing

@testable import PorchlightKit

private let invite = Secret.random()

private func personCode(_ card: PersonCard, invite: Secret? = invite, server: ServerAddress = testServer) -> String {
    PairingCode.person(server: server, invite: invite, card: card).text
}

private let firstCode = PairingCode.first(server: testServer, invite: invite).text

@Suite struct ServerClientTests {
    private let server = FakeServer()
    private let token = Secret.random()
    private var client: ServerClient { ServerClient(server: testServer, token: token, transport: server.transport) }
    private let id = DeviceID(hex: String(repeating: "0a", count: 16))!

    static let problems: [(Int, String, ServerError)] = [
        (400, #"{"error":"bad_request"}"#, .refused("bad_request")),
        (401, #"{"error":"unauthorized"}"#, .unauthorized),
        (403, #"{"error":"invalid_invite"}"#, .invalidInvite),
        (404, #"{"error":"not_found"}"#, .notFound),
        (409, #"{"error":"device_exists"}"#, .deviceExists),
        (409, #"{"error":"out_of_order","last":77}"#, .outOfOrder(last: 77)),
        // Counting on from these would stop the app, or be refused by every server for ever.
        (409, #"{"error":"out_of_order","last":9223372036854775807}"#, .broken),
        (409, #"{"error":"out_of_order","last":9007199254740991}"#, .broken),
        (409, #"{"error":"out_of_order","last":-1}"#, .broken),
        (409, #"{"error":"out_of_order"}"#, .broken),
        (409, #"{"error":"not_active"}"#, .notActive),
        (413, #"{"error":"too_large"}"#, .refused("too_large")),
        (500, #"{"error":"internal"}"#, .broken),
        (502, "", .broken),
        (404, "<html>", .broken),
        (301, "", .broken),
    ]

    @Test(arguments: problems)
    func everyProblemHasItsMeaning(status: Int, body: String, expected: ServerError) async {
        server.answer("PUT /v1/status", .status(status, body))
        await #expect(throws: expected) { try await client.declare(.active, order: 1) }
    }

    @Test func noNetworkIsUnreachable() async {
        server.isOffline = true
        await #expect(throws: ServerError.unreachable) { try await client.newInvite() }
    }

    @Test(arguments: ["", "{}", #"{"invite":"00"}"#])
    func strangeAnswersAreNotTrusted(body: String) async {
        server.answer("POST /v1/invites", .status(201, body))
        await #expect(throws: ServerError.broken) { try await client.newInvite() }
    }

    @Test func aListWithAStrangeItemIsNotTrusted() async {
        server.answer("GET /v1/shares", .status(200, #"{"shares":[{"id":"zz","confirmedByMe":true,"confirmedByPeer":true}]}"#))
        await #expect(throws: ServerError.broken) { try await client.shares() }
    }

    @Test func requestsFollowTheContract() async throws {
        try await client.declare(.paused(seconds: 60), order: 5)
        try await client.declare(.paused(seconds: nil), order: 6)
        _ = try await client.send([id: Data([1, 2, 3])], order: 7)
        #expect(server.requests.allSatisfy { $0.token == "Bearer \(token.hex)" })
        #expect(server.requests[0].json as NSDictionary == ["order": 5, "state": "paused", "seconds": 60] as NSDictionary)
        #expect(server.requests[1].json as NSDictionary == ["order": 6, "state": "paused"] as NSDictionary)
        #expect(server.requests[2].json as NSDictionary
            == ["order": 7, "positions": [["to": id.hex, "box": "AQID"]]] as NSDictionary)
    }

    @Test func registrationCarriesNoToken() async throws {
        try await client.register(id, invite: invite)
        #expect(server.requests[0].token == nil)
        #expect(server.requests[0].json as NSDictionary
            == ["id": id.hex, "invite": invite.hex, "token": token.hex] as NSDictionary)
    }

    @Test func positionsAreRead() async throws {
        server.answer("GET /v1/positions", .status(200, """
            {"now":100,"self":{"state":"active","since":1},"peers":[
             {"id":"\(id.hex)","state":"paused","since":50,"until":90},
             {"id":"\(id.hex)","state":"active","since":60,"box":"AQID","receivedAt":95}]}
            """))
        let found = try await client.positions()
        #expect(found.now == 100)
        #expect(found.me == .init(state: .active, since: 1, until: nil))
        #expect(found.peers == [
            .init(id: id, status: .init(state: .paused, since: 50, until: 90), box: nil, receivedAt: nil),
            .init(id: id, status: .init(state: .active, since: 60, until: nil), box: Data([1, 2, 3]), receivedAt: 95),
        ])
    }
}

@Suite struct PairingTests {
    private let phone = Phone()
    private let server = FakeServer()

    private func pairing() -> (Pairing, AccountStore) {
        let store = phone.launch()
        return (Pairing(accounts: store, transport: server.transport), store)
    }

    private func registeredPairing() async throws -> (Pairing, AccountStore) {
        let (pairing, store) = pairing()
        #expect(try await pairing.scan(firstCode, myName: "Anna") == .registered)
        server.forget()
        return (pairing, store)
    }

    @Test func firstCodeRegistersThisPhone() async throws {
        let (pairing, store) = pairing()
        #expect(try await pairing.scan(firstCode, myName: "Anna") == .registered)
        let account = try ready(store)
        #expect(account.isRegistered)
        #expect(server.requests.map(\.json) as NSArray
            == [["id": account.identity.id.hex, "invite": invite.hex, "token": account.token.hex]] as NSArray)
        await #expect(throws: PairingProblem.alreadyRegistered) { try await pairing.scan(firstCode, myName: "Anna") }
    }

    @Test func readingACodeSharesNothing() async throws {
        let (pairing, store) = pairing()
        let marco = somebody("Marco")
        #expect(try await pairing.scan(personCode(marco), myName: "Anna") == .person(marco, isKnown: false, sameName: nil))
        #expect(server.calls == ["POST /v1/devices"])
        #expect(store.people.all.isEmpty)
    }

    @Test func confirmingSharesWithThem() async throws {
        let (pairing, store) = try await registeredPairing()
        let marco = somebody("Marco", .android)
        server.answer("POST /v1/shares/\(marco.contact.id.hex)/confirm", .status(200, #"{"active":false}"#), .status(200, #"{"active":true}"#))
        #expect(try await pairing.confirm(marco) == false)
        #expect(store.people.all.map(\.card) == [marco])
        #expect(try await pairing.confirm(marco))
        #expect(store.people.all.count == 1)
    }

    /// While this phone is paused or blocked the server says nothing about the others: only this answer tells.
    @Test func agreementIsKnownFromTheAnswer() async throws {
        let (pairing, store) = try await registeredPairing()
        let marco = somebody()
        server.answer("POST /v1/shares/\(marco.contact.id.hex)/confirm", .status(200, #"{"active":false}"#), .status(200, #"{"active":true}"#))
        #expect(try await !pairing.confirm(marco))
        #expect(store.people[marco.contact.id]?.status == nil)
        #expect(try await pairing.confirm(marco))
        #expect(store.people[marco.contact.id]?.status?.state == .active)
        #expect(store.people[marco.contact.id]?.hasAgreed == true)
    }

    /// They stopped, and now start again: they have to read my code once more.
    @Test func pairingAgainWaitsForThemAgain() async throws {
        let (pairing, store) = try await registeredPairing()
        let marco = somebody()
        _ = try await pairing.confirm(marco)
        try store.people.change(marco.contact.id) { $0.hasAgreed = true; $0.status = nil }
        server.answer("POST /v1/shares/\(marco.contact.id.hex)/confirm", .status(200, #"{"active":false}"#))
        _ = try await pairing.confirm(marco)
        #expect(store.people[marco.contact.id]?.hasAgreed == false)
    }

    /// "Who sees me" says since when: not since before they had stopped.
    @Test(arguments: [true, false])
    func pairingAgainAfterAnInterruptionStartsANewTime(agreesAtOnce: Bool) async throws {
        let (pairing, store) = try await registeredPairing()
        let marco = somebody()
        let id = marco.contact.id
        var old = Person(card: marco, since: Date(timeIntervalSince1970: 1_000))
        old.lastCounter = 9
        old.hasAgreed = true
        try store.people.put(old)
        server.answer("POST /v1/shares/\(id.hex)/confirm", .status(200, #"{"active":\#(agreesAtOnce)}"#))
        _ = try await pairing.confirm(marco)
        #expect(try #require(store.people[id]).since > Date.now - 60)
        #expect(store.people[id]?.lastCounter == 9)
    }

    /// Who never agreed has never seen me: removing them must not add somebody to "Who sees me".
    @Test func onlyWhoSawMeIsStillCounted() async throws {
        let (_, store) = try await registeredPairing()
        let (marco, luca) = (somebody("Marco"), somebody("Luca"))
        var watcher = Person(card: marco, since: .now)
        watcher.hasAgreed = true
        watcher.status = Snapshot.Status(state: .active, since: 5)
        try store.people.put(watcher)
        try store.people.put(Person(card: luca, since: .now))
        try store.people.revoke(luca.contact.id)
        #expect(store.people.revokedWatchers == 0)
        try store.people.revoke(marco.contact.id)
        #expect(store.people.revokedWatchers == 1)
        #expect(store.people.revoked == [luca.contact.id, marco.contact.id])
        try store.people.forget(marco.contact.id)
        #expect(store.people.revokedWatchers == 0)
        try store.people.forget(luca.contact.id)
        #expect(store.people.revoked.isEmpty)
    }

    /// Version 0.8 did not write who had seen me: until the server knows, better one too many.
    @Test func removedPeopleOfAnEarlierVersionAreCounted() async throws {
        let phone = Phone()
        let store = phone.launch()
        _ = try store.create(server: testServer, name: "Anna")
        let luca = somebody("Luca")
        try store.people.put(Person(card: luca, since: .now))
        try store.people.revoke(luca.contact.id)
        var file = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: phone.peopleFile)) as? [String: Any])
        #expect(file.removeValue(forKey: "neverSawMe") != nil)
        try JSONSerialization.data(withJSONObject: file).write(to: phone.peopleFile)
        let next = phone.launch()
        _ = try ready(next)
        #expect(next.people.revokedWatchers == 1)
    }

    /// While this phone is paused it does not learn that they had stopped: only this answer tells.
    @Test func anInterruptionDuringMyPauseStartsANewTime() async throws {
        let (pairing, store) = try await registeredPairing()
        let marco = somebody()
        let id = marco.contact.id
        var old = Person(card: marco, since: Date(timeIntervalSince1970: 1_000))
        old.hasAgreed = true
        old.status = Snapshot.Status(state: .active, since: 5)
        try store.people.put(old)
        server.answer("POST /v1/shares/\(id.hex)/confirm", .status(200, #"{"active":false}"#))
        _ = try await pairing.confirm(marco)
        #expect(try #require(store.people[id]).since > Date.now - 60)
    }

    /// Reading the code once more, while they still have to agree or while all is well, changes nothing.
    @Test(arguments: [true, false])
    func confirmingWithoutAnInterruptionKeepsTheTime(sharing: Bool) async throws {
        let (pairing, store) = try await registeredPairing()
        let marco = somebody()
        let since = Date(timeIntervalSince1970: 1_000)
        var person = Person(card: marco, since: since)
        if sharing {
            person.hasAgreed = true
            person.status = Snapshot.Status(state: .paused, since: 5)
        }
        try store.people.put(person)
        _ = try await pairing.confirm(marco)
        #expect(store.people[marco.contact.id]?.since == since)
    }

    /// While this phone is paused or blocked, the positions say nothing about the others.
    @Test func agreementIsReadAlsoWhileHidden() async throws {
        let (pairing, _) = try await registeredPairing()
        let id = somebody().contact.id
        func item(_ mine: Bool, _ theirs: Bool) -> FakeServer.Answer {
            .status(200, #"{"now":5,"shares":[{"id":"\#(id.hex)","confirmedByMe":\#(mine),"confirmedByPeer":\#(theirs)}]}"#)
        }
        server.answer("GET /v1/shares", item(true, false), item(false, true), item(true, true), .status(200, #"{"now":5,"shares":[]}"#))
        #expect(try await !pairing.hasAgreed(id))
        #expect(try await !pairing.hasAgreed(id))
        #expect(try await pairing.hasAgreed(id))
        #expect(try await !pairing.hasAgreed(id))
    }

    /// The network can take a minute to give up: the person must disappear before.
    @Test func leavingIsLocalAndImmediate() async throws {
        let (pairing, store) = try await registeredPairing()
        let marco = somebody()
        _ = try await pairing.confirm(marco)
        server.forget()
        try pairing.leave(marco.contact.id)
        #expect(store.people.all.isEmpty)
        #expect(store.people.revoked == [marco.contact.id])
        #expect(server.calls.isEmpty)
        try await pairing.finishRevocations()
        #expect(server.calls == ["DELETE /v1/shares/\(marco.contact.id.hex)"])
        #expect(store.people.revoked.isEmpty)
    }

    @Test func oldPhoneIsDeletedAsSoonAsTheServerAnswers() async throws {
        let (_, store) = try await registeredPairing()
        let old = try ready(store)
        try FileManager.default.removeItem(at: phone.peopleFile)
        let again = phone.launch()
        _ = again.load()
        let pairing = Pairing(accounts: again, transport: server.transport)
        server.isOffline = true
        await pairing.deletePrevious()
        server.isOffline = false
        server.forget()
        await Pairing(accounts: phone.launch(), transport: server.transport).deletePrevious()
        #expect(server.calls == ["DELETE /v1/devices/me"])
        #expect(server.requests.first?.token == "Bearer \(old.token.hex)")
        await Pairing(accounts: phone.launch(), transport: server.transport).deletePrevious()
        #expect(server.calls.count == 1)
    }

    @Test func oldPhoneAlreadyGoneIsForgotten() async throws {
        _ = try await registeredPairing()
        try FileManager.default.removeItem(at: phone.peopleFile)
        _ = phone.launch().load()
        server.answer("DELETE /v1/devices/me", .problem(401, "unauthorized"))
        await Pairing(accounts: phone.launch(), transport: server.transport).deletePrevious()
        #expect(phone.launch().previous.isEmpty)
    }

    @Test func nobodyIsAddedWhenTheServerDoesNotAnswer() async throws {
        let (pairing, store) = try await registeredPairing()
        server.isOffline = true
        await #expect(throws: PairingProblem.server(.unreachable)) { try await pairing.confirm(somebody()) }
        #expect(store.people.all.isEmpty)
    }

    @Test func confirmingAgainKeepsWhatIsKnown() async throws {
        let (pairing, store) = try await registeredPairing()
        let marco = somebody("Marco")
        _ = try await pairing.confirm(marco)
        let received = Received(position: position(counter: 9), receivedAt: 5)
        try store.people.change(marco.contact.id) { $0.lastCounter = 9; $0.last = received }
        let before = store.people[marco.contact.id]!
        #expect(try await pairing.scan(personCode(marco), myName: "Anna") == .person(marco, isKnown: true, sameName: nil))
        _ = try await pairing.confirm(PersonCard(contact: marco.contact, name: "Papà", platform: .ios)!)
        let after = store.people[marco.contact.id]!
        #expect(after.card.name == "Papà")
        #expect((after.lastCounter, after.since) == (9, before.since))
        #expect(after.last == received)
    }

    /// The same request must go out again: the server recognises it only if nothing changed.
    @Test func lostAnswerCanBeRepeatedAfterARestart() async throws {
        server.answer("POST /v1/devices", .lost, .status(200, ""))
        await #expect(throws: PairingProblem.server(.unreachable)) { try await pairing().0.scan(firstCode, myName: "Anna") }
        #expect(try await pairing().0.scan(firstCode, myName: "Anna") == .registered)
        #expect(server.requests.count == 2)
        #expect(server.requests[0].json as NSDictionary == server.requests[1].json as NSDictionary)
    }

    @Test func expiredInviteAsksForAnotherCode() async throws {
        server.answer("POST /v1/devices", .problem(403, "invalid_invite"))
        await #expect(throws: PairingProblem.inviteExpired) { try await pairing().0.scan(firstCode, myName: "Anna") }
        #expect(try ready(phone.launch()).isRegistered == false)
    }

    @Test func aWrongFirstCodeCanBeCorrected() async throws {
        server.answer("POST /v1/devices", .problem(403, "invalid_invite"), .status(201, ""))
        await #expect(throws: PairingProblem.inviteExpired) { try await pairing().0.scan(firstCode, myName: "Anna") }
        let other = ServerAddress("https://example.net")!
        let (pairing, store) = pairing()
        #expect(try await pairing.scan(PairingCode.first(server: other, invite: invite).text, myName: "Anna") == .registered)
        #expect(try ready(store).server == other)
    }

    @Test func codesThatCannotBeUsedSayWhy() async throws {
        let (pairing, store) = try await registeredPairing()
        let me = try ready(store)
        let mine = PersonCard(contact: me.identity.contact, name: "Anna", platform: .ios)!
        await #expect(throws: PairingProblem.ownCode) { try await pairing.scan(personCode(mine), myName: "Anna") }
        await #expect(throws: PairingProblem.otherServer) {
            try await pairing.scan(personCode(somebody(), server: ServerAddress("https://example.net")!), myName: "Anna")
        }
        await #expect(throws: PairingProblem.code(.notPorchlight)) { try await pairing.scan("ciao", myName: "Anna") }
        #expect(server.calls.isEmpty)
    }

    @Test func newPhoneNeedsACodeWithAnInvite() async throws {
        await #expect(throws: PairingProblem.needsInvite) {
            try await pairing().0.scan(personCode(somebody(), invite: nil), myName: "Anna")
        }
        guard case .new = phone.launch().load() else { Issue.record("account created"); return }
    }

    @Test func registeredPhoneDoesNotUseTheInvite() async throws {
        let (pairing, _) = try await registeredPairing()
        _ = try await pairing.scan(personCode(somebody()), myName: "Anna")
        _ = try await pairing.scan(personCode(somebody(), invite: nil), myName: "Anna")
        #expect(server.calls.isEmpty)
    }

    @Test func anotherKeyForTheSamePhoneIsRefused() async throws {
        let (pairing, store) = try await registeredPairing()
        let marco = somebody("Marco")
        _ = try await pairing.confirm(marco)
        let fake = PersonCard(contact: Contact(id: marco.contact.id, publicKey: Identity.create().publicKey)!, name: "Marco", platform: .ios)!
        await #expect(throws: PairingProblem.keyChanged(name: "Marco")) { try await pairing.scan(personCode(fake), myName: "Anna") }
        #expect(store.people.all.map(\.card) == [marco])
    }

    @Test func newPhoneOfSomebodyKnownReplacesTheOldOneOnlyWhenAsked() async throws {
        let (pairing, store) = try await registeredPairing()
        let old = somebody("Marco"), new = somebody("marco")
        _ = try await pairing.confirm(old)
        guard case .person(new, isKnown: false, sameName: let same?) = try await pairing.scan(personCode(new), myName: "Anna") else {
            Issue.record("not noticed"); return
        }
        #expect(same.card == old)
        #expect(store.people.all.count == 1)
        _ = try await pairing.confirm(new, replacing: old.contact.id)
        #expect(store.people.all.map(\.card) == [new])
        #expect(server.calls.suffix(2) == [
            "DELETE /v1/shares/\(old.contact.id.hex)", "POST /v1/shares/\(new.contact.id.hex)/confirm",
        ])
    }

    @Test func myCodeCarriesAFreshInvite() async throws {
        let (pairing, store) = try await registeredPairing()
        let me = try ready(store)
        guard case .person(testServer, let invite?, let card) = try await pairing.myCode() else { Issue.record("no invite"); return }
        #expect(invite.hex == String(repeating: "ab", count: 32))
        #expect(card == PersonCard(contact: me.identity.contact, name: "Anna", platform: .ios))
    }

    // MARK: Goodbye

    @Test func revokingWithoutNetworkIsFinishedLater() async throws {
        let (pairing, store) = try await registeredPairing()
        let marco = somebody("Marco")
        _ = try await pairing.confirm(marco)
        server.isOffline = true
        await #expect(throws: PairingProblem.server(.unreachable)) { try await pairing.revoke(marco.contact.id) }
        #expect(store.people.all.isEmpty)
        #expect(store.people.revoked == [marco.contact.id])

        server.isOffline = false
        server.forget()
        let (again, reopened) = self.pairing()
        try await again.finishRevocations()
        #expect(server.calls == ["DELETE /v1/shares/\(marco.contact.id.hex)"])
        #expect(reopened.people.revoked.isEmpty)
    }

    @Test func revokingSomebodyAlreadyGoneIsDone() async throws {
        let (pairing, store) = try await registeredPairing()
        let marco = somebody("Marco")
        _ = try await pairing.confirm(marco)
        server.answer("DELETE /v1/shares/\(marco.contact.id.hex)", .problem(404, "not_found"))
        try await pairing.revoke(marco.contact.id)
        #expect(store.people.revoked.isEmpty)
    }

    /// Otherwise the goodbye, arriving late, would undo the new agreement.
    @Test func oldGoodbyeReachesTheServerBeforeANewAgreement() async throws {
        let (pairing, _) = try await registeredPairing()
        let marco = somebody("Marco")
        _ = try await pairing.confirm(marco)
        server.isOffline = true
        try? await pairing.revoke(marco.contact.id)
        await #expect(throws: PairingProblem.server(.unreachable)) { try await pairing.confirm(marco) }
        server.isOffline = false
        server.forget()
        _ = try await pairing.confirm(marco)
        #expect(server.calls == ["DELETE /v1/shares/\(marco.contact.id.hex)", "POST /v1/shares/\(marco.contact.id.hex)/confirm"])
    }

    // MARK: Forgotten by the server

    @Test func unknownTokenAsksForANewInviteAndKeepsTheIdentity() async throws {
        let (pairing, store) = try await registeredPairing()
        let id = try ready(store).identity.id
        server.answer("POST /v1/invites", .problem(401, "unauthorized"))
        await #expect(throws: PairingProblem.notRegistered) { try await pairing.myCode() }
        #expect(try ready(store).isRegistered == false)
        let marco = somebody()
        _ = try await pairing.scan(personCode(marco), myName: "Anna")
        #expect(try ready(store).identity.id == id)
        #expect(try ready(store).isRegistered)
    }

    /// Whoever is already here belongs to the first server.
    @Test func aForgottenPhoneDoesNotChangeServerSilently() async throws {
        let (pairing, store) = try await registeredPairing()
        _ = try await pairing.confirm(somebody("Marco"))
        try store.change { $0.isRegistered = false }
        await #expect(throws: PairingProblem.otherServer) {
            try await pairing.scan(personCode(somebody(), server: ServerAddress("https://example.net")!), myName: "Anna")
        }
        #expect(store.people.all.count == 1)
    }

    @Test func lockedPhoneDoesNothing() async throws {
        _ = try await registeredPairing()
        phone.vault.isLocked = true
        await #expect(throws: PairingProblem.storage) { try await pairing().0.scan(firstCode, myName: "Anna") }
        #expect(server.calls.isEmpty)
    }
}
