import Foundation
import SealedMessage
import Synchronization
import Testing

@testable import PorchlightKit

/// A vault, a folder and a clock that belong to one test.
final class Phone: Sendable {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let vault = MemoryVault(), previous = MemoryVault()
    private let milliseconds = Mutex<Int64>(1_000_000)

    init() { try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    var now: Int64 { milliseconds.withLock { $0 } }
    func setClock(_ value: Int64) { milliseconds.withLock { $0 = value } }

    /// The same phone after the app was closed and opened again.
    func launch() -> AccountStore {
        AccountStore(vault: vault, previous: previous, people: PeopleStore(folder: folder)) { [self] in now }
    }

    var peopleFile: URL { folder.appending(path: "people.json") }
}

let testServer = ServerAddress("https://example.org")!

func somebody(_ name: String = "Marco", _ platform: Platform = .ios) -> PersonCard {
    PersonCard(contact: Identity.create().contact, name: name, platform: platform)!
}

func ready(_ store: AccountStore) throws -> Account {
    guard case .ready(let account) = store.load() else { throw Problem.notReady }
    return account
}

enum Problem: Error { case notReady }

func position(counter: Int64, fixedAt: Int64 = 100, sentAt: Int64 = 100, isMoving: Bool = false) -> Position {
    Position(isMoving: isMoving, battery: 70, counter: counter, fixedAt: fixedAt, sentAt: sentAt, latE7: 1, lonE7: 2, accuracyM: 30)
}

@Suite struct AccountStoreTests {
    private let phone = Phone()

    @Test func newPhoneHasNoAccount() {
        guard case .new(startsOver: false) = phone.launch().load() else { Issue.record("not new"); return }
    }

    @Test func accountOutlivesTheProcess() throws {
        let created = try phone.launch().create(server: testServer, name: "Anna")
        let found = try ready(phone.launch())
        #expect(found.identity.id == created.identity.id)
        #expect(found.identity.secretKey == created.identity.secretKey)
        #expect(found.token == created.token)
        #expect(found.server == testServer)
        #expect(found.name == "Anna")
        #expect(!found.isRegistered)
    }

    @Test func registrationIsRemembered() throws {
        let store = phone.launch()
        _ = try store.create(server: testServer, name: "Anna")
        try store.change { $0.isRegistered = true }
        #expect(try ready(phone.launch()).isRegistered)
    }

    /// iOS can start the app after a restart, before the phone is unlocked.
    @Test func lockedVaultNeverCreatesAnIdentity() throws {
        let id = try phone.launch().create(server: testServer, name: "Anna").identity.id
        phone.vault.isLocked = true
        let store = phone.launch()
        guard case .locked = store.load() else { Issue.record("not locked"); return }
        #expect(throws: (any Error).self) { try store.create(server: testServer, name: "Anna") }
        #expect(throws: (any Error).self) { try store.nextOrder() }
        phone.vault.isLocked = false
        #expect(try ready(store).identity.id == id)
    }

    /// The vault outlives the app on an iPhone: after a new installation only the people are missing.
    @Test func vaultWithoutPeopleFileStartsAgain() throws {
        let store = phone.launch()
        let old = try store.create(server: testServer, name: "Anna")
        try store.change { $0.isRegistered = true }
        try FileManager.default.removeItem(at: phone.peopleFile)
        guard case .new(startsOver: true) = phone.launch().load() else { Issue.record("kept"); return }
        guard case .new(startsOver: false) = phone.launch().load() else { Issue.record("came back"); return }
        // The server still has to hear that the old phone is gone.
        #expect(phone.launch().previous.map(\.token) == [old.token])
        phone.launch().forgetPrevious(old.identity.id)
        #expect(phone.launch().previous.isEmpty)
    }

    @Test func phoneThatWasNeverRegisteredLeavesNothingBehind() throws {
        _ = try phone.launch().create(server: testServer, name: "Anna")
        try FileManager.default.removeItem(at: phone.peopleFile)
        guard case .new(startsOver: true) = phone.launch().load() else { Issue.record("kept"); return }
        #expect(phone.launch().previous.isEmpty)
    }

    /// The file can come back from a copy; the key never does.
    @Test func peopleWithoutVaultAreDiscarded() throws {
        let store = phone.launch()
        _ = try store.create(server: testServer, name: "Anna")
        try store.people.put(Person(card: somebody(), since: .now))
        try phone.vault.delete()
        let again = phone.launch()
        guard case .new(startsOver: true) = again.load() else { Issue.record("kept"); return }
        #expect(again.people.all.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: phone.peopleFile.path))
    }

    @Test func peopleOfAnotherIdentityAreDiscarded() throws {
        let store = phone.launch()
        _ = try store.create(server: testServer, name: "Anna")
        let foreign = PeopleStore(folder: phone.folder)
        try foreign.start(owner: Identity.create().id)
        guard case .new(startsOver: true) = phone.launch().load() else { Issue.record("kept"); return }
    }

    @Test func damagedFilesStartAgain() throws {
        _ = try phone.launch().create(server: testServer, name: "Anna")
        try Data("{".utf8).write(to: phone.peopleFile)
        guard case .new(startsOver: true) = phone.launch().load() else { Issue.record("kept"); return }
        try phone.vault.write(Data("{".utf8))
        guard case .new(startsOver: true) = phone.launch().load() else { Issue.record("kept"); return }
    }

    /// Not the same as damaged: it may only be locked, and what it holds cannot be made again.
    @Test func peopleFileThatCannotBeOpenedIsKept() throws {
        let store = phone.launch()
        _ = try store.create(server: testServer, name: "Anna")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: phone.peopleFile.path)
        guard case .locked = phone.launch().load() else { Issue.record("not locked"); return }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: phone.peopleFile.path)
        _ = try ready(phone.launch())
    }

    /// Before the first unlock the Keychain may also say that there is nothing: the file knows better.
    @Test func emptyVaultWithALockedFileIsLocked() throws {
        let store = phone.launch()
        _ = try store.create(server: testServer, name: "Anna")
        let secret = try phone.vault.read()!
        try phone.vault.delete()
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: phone.peopleFile.path)
        guard case .locked = phone.launch().load() else { Issue.record("not locked"); return }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: phone.peopleFile.path)
        try phone.vault.write(secret)
        _ = try ready(phone.launch())
    }

    @Test func anExistingAccountIsNotReplaced() throws {
        let store = phone.launch()
        let first = try store.create(server: testServer, name: "Anna")
        #expect(throws: (any Error).self) { try store.create(server: testServer, name: "Anna") }
        #expect(try ready(store).identity.id == first.identity.id)
    }

    @Test func eraseLeavesNothing() throws {
        let store = phone.launch()
        _ = try store.create(server: testServer, name: "Anna")
        try store.erase()
        #expect(try phone.vault.read() == nil)
        #expect(!FileManager.default.fileExists(atPath: phone.peopleFile.path))
        guard case .new(startsOver: false) = store.load() else { Issue.record("kept"); return }
    }
}

@Suite struct OrderTests {
    private let phone = Phone()

    @Test func orderFollowsTheClock() throws {
        let store = phone.launch()
        _ = try store.create(server: testServer, name: "Anna")
        #expect(try store.nextOrder() == 1_000_000)
        #expect(try store.nextOrder() == 1_000_001)
        phone.setClock(2_000_000)
        #expect(try store.nextOrder() == 2_000_000)
    }

    @Test func orderGrowsWhenTheClockGoesBack() throws {
        _ = try phone.launch().create(server: testServer, name: "Anna")
        #expect(try phone.launch().nextOrder() == 1_000_000)
        phone.setClock(5)
        #expect(try phone.launch().nextOrder() == 1_000_001)
    }

    @Test func orderJumpsToTheServersLast() throws {
        let store = phone.launch()
        _ = try store.create(server: testServer, name: "Anna")
        #expect(try store.nextOrder(after: 9_000_000) == 9_000_001)
        #expect(try store.nextOrder() == 9_000_002)
        #expect(try store.nextOrder(after: 3) == 9_000_003)
    }

    /// Given out and not stored, a number could be used twice after a crash.
    @Test func orderIsStoredBeforeItIsReturned() throws {
        let store = phone.launch()
        _ = try store.create(server: testServer, name: "Anna")
        phone.vault.refusesWrites = true
        #expect(throws: (any Error).self) { try store.nextOrder() }
        phone.vault.refusesWrites = false
        #expect(try store.nextOrder() == 1_000_000)
        #expect(try ready(phone.launch()).counter == 1_000_000)
    }

    @Test func ordersAreNeverRepeatedAcrossThreads() async throws {
        let store = phone.launch()
        _ = try store.create(server: testServer, name: "Anna")
        let orders = try await withThrowingTaskGroup(of: Int64.self) { group in
            for _ in 0..<200 { group.addTask { try store.nextOrder() } }
            return try await group.reduce(into: Set<Int64>()) { $0.insert($1) }
        }
        #expect(orders.count == 200)
    }
}

@Suite struct PeopleStoreTests {
    private let phone = Phone()

    private func store() throws -> PeopleStore {
        let store = phone.launch()
        if case .new = store.load() { _ = try store.create(server: testServer, name: "Anna") }
        return store.people
    }

    @Test func peopleOutliveTheProcess() throws {
        let card = somebody("Zoë", .android)
        var person = Person(card: card, since: Date(timeIntervalSince1970: 50))
        person.lastCounter = 7
        person.last = Received(position: position(counter: 7), receivedAt: 120)
        try store().put(person)
        #expect(try store().all == [person])
    }

    @Test func peopleAreSortedByName() throws {
        let people = try store()
        for name in ["marco", "Zoë", "Anna", "Élodie"] { try people.put(Person(card: somebody(name), since: .now)) }
        #expect(people.all.map(\.card.name) == ["Anna", "Élodie", "marco", "Zoë"])
    }

    @Test func puttingTheSamePersonReplacesThem() throws {
        let people = try store()
        let card = somebody("Marco")
        try people.put(Person(card: card, since: .now))
        try people.put(Person(card: PersonCard(contact: card.contact, name: "Papà", platform: .ios)!, since: .now))
        #expect(people.all.map(\.card.name) == ["Papà"])
    }

    @Test func changesToSomebodyRemovedAreIgnored() throws {
        let people = try store()
        let person = Person(card: somebody(), since: .now)
        try people.put(person)
        try people.revoke(person.id)
        try people.change(person.id) { $0.lastCounter = 5 }
        #expect(people.all.isEmpty)
        #expect(try store().all.isEmpty)
    }

    @Test func failedWriteChangesNothing() throws {
        let people = try store()
        try people.put(Person(card: somebody("Marco"), since: .now))
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: phone.folder.path)
        #expect(throws: (any Error).self) { try people.put(Person(card: somebody("Zoë"), since: .now)) }
        #expect(people.all.map(\.card.name) == ["Marco"])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: phone.folder.path)
    }
}
