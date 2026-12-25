import Foundation
import SealedMessage
import Synchronization

/// This phone, as known to one server.
public struct Account: Sendable {
    public let identity: Identity
    public let token: Secret
    public let server: ServerAddress
    public var name: String
    public var isRegistered = false
    /// How the others see me. Nil: with my initial.
    public var figure: Figure?
    /// The last number given to a request or a message.
    public internal(set) var counter: Int64 = 0
}

extension Account: Codable {
    private enum CodingKeys: CodingKey { case id, publicKey, secretKey, token, server, name, isRegistered, figure, counter }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) throws -> String { try values.decode(String.self, forKey: key) }
        guard let id = DeviceID(hex: try text(.id)),
              let identity = Identity(
                id: id, publicKey: try values.decode(Data.self, forKey: .publicKey),
                secretKey: try values.decode(Data.self, forKey: .secretKey)
              ),
              let token = Secret(hex: try text(.token)), let server = ServerAddress(try text(.server))
        else { throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "account")) }
        self.init(
            identity: identity, token: token, server: server, name: try text(.name),
            isRegistered: try values.decode(Bool.self, forKey: .isRegistered),
            figure: try values.decodeIfPresent(UInt8.self, forKey: .figure).flatMap(Figure.init),
            counter: try values.decode(Int64.self, forKey: .counter)
        )
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(identity.id.hex, forKey: .id)
        try values.encode(identity.publicKey, forKey: .publicKey)
        try values.encode(identity.secretKey, forKey: .secretKey)
        try values.encode(token.hex, forKey: .token)
        try values.encode(server.text, forKey: .server)
        try values.encode(name, forKey: .name)
        try values.encode(isRegistered, forKey: .isRegistered)
        try values.encodeIfPresent(figure?.rawValue, forKey: .figure)
        try values.encode(counter, forKey: .counter)
    }
}

public enum AccountState: Sendable {
    case ready(Account)
    /// `startsOver`: something was here and could not be used, so the shares of before are gone.
    case new(startsOver: Bool)
    /// Nothing can be read yet: the phone has to be unlocked first.
    case locked
}

public enum AccountError: Error { case noAccount, alreadyExists }

/// Identity, token and counter live in one item of the vault: losing only one of
/// them would make this phone unreadable for the others.
public final class AccountStore: Sendable {
    public let people: PeopleStore

    private let vault: any SecretVault
    private let old: any SecretVault
    private let milliseconds: @Sendable () -> Int64
    private let turn = Mutex(())

    /// `previous` keeps the accounts that are no longer used, until their server has deleted them.
    public init(
        vault: any SecretVault, previous: any SecretVault, people: PeopleStore,
        milliseconds: @escaping @Sendable () -> Int64 = { Int64(Date.now.timeIntervalSince1970 * 1_000) }
    ) {
        self.vault = vault
        old = previous
        self.people = people
        self.milliseconds = milliseconds
    }

    /// The vault outlives the app and the file can come back from a copy: the
    /// account is good only when both are there and belong together.
    public func load() -> AccountState {
        turn.withLock { _ in
            let data: Data?
            do { data = try vault.read() } catch { return .locked }
            let account = data.flatMap { try? JSONDecoder().decode(Account.self, from: $0) }
            let contents = people.open()
            switch contents {
            case .locked: return .locked
            case .ready(let owner) where owner == account?.identity.id: return .ready(account!)
            default: break
            }
            // The others would keep seeing a phone that no longer answers.
            if let account, account.isRegistered { try? keep(account) }
            do { try discard() } catch { return .locked }
            return .new(startsOver: data != nil || contents != .missing)
        }
    }

    /// The accounts of before, which their server may still know.
    var previous: [Account] { turn.withLock { _ in (try? readPrevious()) ?? [] } }

    func forgetPrevious(_ id: DeviceID) {
        turn.withLock { _ in
            guard let left = try? readPrevious().filter({ $0.identity.id != id }) else { return }
            if left.isEmpty { try? old.delete() } else { try? writePrevious(left) }
        }
    }

    private func keep(_ account: Account) throws {
        try writePrevious(readPrevious().filter { $0.identity.id != account.identity.id } + [account])
    }

    private func readPrevious() throws -> [Account] {
        guard let data = try old.read() else { return [] }
        if let all = try? JSONDecoder().decode([Account].self, from: data) { return all }
        // Up to version 0.2 there was only one, on its own.
        return (try? JSONDecoder().decode(Account.self, from: data)).map { [$0] } ?? []
    }

    private func writePrevious(_ accounts: [Account]) throws { try old.write(JSONEncoder().encode(accounts)) }

    /// The people file comes first: a vault without it means a new installation.
    public func create(server: ServerAddress, name: String) throws -> Account {
        try turn.withLock { _ in
            guard try vault.read() == nil else { throw AccountError.alreadyExists }
            let account = Account(identity: .create(), token: .random(), server: server, name: name)
            try people.start(owner: account.identity.id)
            try write(account)
            return account
        }
    }

    public func change(_ change: (inout Account) -> Void) throws {
        try turn.withLock { _ in
            var account = try current()
            change(&account)
            try write(account)
        }
    }

    /// A number higher than every earlier one, already stored when it is returned.
    /// `last` is what the server reports after refusing a lower number.
    public func nextOrder(after last: Int64 = 0) throws -> Int64 {
        try turn.withLock { _ in
            var account = try current()
            account.counter = max(account.counter + 1, last + 1, milliseconds())
            try write(account)
            return account.counter
        }
    }

    /// Empties this phone at once. The server is told by `Pairing.deletePrevious`.
    public func retire() throws {
        try turn.withLock { _ in
            if let data = try vault.read(), let account = try? JSONDecoder().decode(Account.self, from: data), account.isRegistered {
                try keep(account)
            }
            try discard()
        }
    }

    public func erase() throws {
        try turn.withLock { _ in try discard() }
    }

    private func current() throws -> Account {
        guard let data = try vault.read() else { throw AccountError.noAccount }
        return try JSONDecoder().decode(Account.self, from: data)
    }

    private func write(_ account: Account) throws {
        try vault.write(JSONEncoder().encode(account))
    }

    private func discard() throws {
        try vault.delete()
        try people.erase()
    }
}
