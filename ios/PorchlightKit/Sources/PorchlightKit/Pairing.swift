import Foundation
import SealedMessage

public enum PairingProblem: Error, Equatable {
    case code(PairingError)
    /// The code shown by this same phone.
    case ownCode
    case otherServer
    case alreadyRegistered
    /// The code of a person, read by a phone that the server does not know and without an invite.
    case needsInvite
    case inviteExpired
    /// The same phone with another key. It never happens by itself: the old one must be removed first.
    case keyChanged(name: String)
    /// The other phone is no longer on the server.
    case unknownPhone
    /// The server no longer knows this phone: a new invite is needed.
    case notRegistered
    case server(ServerError)
    /// The phone is locked, or its storage does not answer.
    case storage
}

public enum Scanned: Equatable, Sendable {
    /// This phone is the first one of its server.
    case registered
    /// `sameName` is somebody already here under the same name, perhaps with their old phone.
    case person(PersonCard, isKnown: Bool, sameName: Person?)
}

/// Pairs phones in person: read the other code, agree, show one's own.
public struct Pairing: Sendable {
    /// How long the server keeps an invite.
    public static let inviteLife: TimeInterval = 10 * 60

    private let accounts: AccountStore
    private let transport: Transport

    public init(accounts: AccountStore, transport: @escaping Transport = ServerClient.network) {
        self.accounts = accounts
        self.transport = transport
    }

    /// Reads a code and, when this phone is new, registers it. Nothing is shared yet.
    public func scan(_ text: String, myName: String) async throws(PairingProblem) -> Scanned {
        let code: PairingCode
        do { code = try PairingCode(text: text) } catch { throw .code(error) }
        let known = try account()
        switch code {
        case .first(let server, let invite):
            if known?.isRegistered == true { throw .alreadyRegistered }
            try await register(known, server, invite, myName)
            return .registered
        case .person(let server, let invite, let card):
            if card.contact.id == known?.identity.id { throw .ownCode }
            if known?.isRegistered != true {
                guard let invite else { throw .needsInvite }
                try await register(known, server, invite, myName)
            } else if known?.server != server {
                throw .otherServer
            }
            let found = accounts.people[card.contact.id]
            if let found, found.card.contact != card.contact { throw .keyChanged(name: found.card.name) }
            let sameName = accounts.people.all.first {
                $0.id != card.contact.id && $0.card.name.localizedCaseInsensitiveCompare(card.name) == .orderedSame
            }
            return .person(card, isKnown: found != nil, sameName: sameName)
        }
    }

    /// Agrees to share with somebody whose code was just read. `replacing` is
    /// their old phone. True when they have agreed too.
    public func confirm(_ card: PersonCard, replacing old: DeviceID? = nil) async throws(PairingProblem) -> Bool {
        let account = try registered()
        let id = card.contact.id
        if let old { try await revoke(old) }
        // An earlier goodbye must reach the server first, or it would undo this.
        try await finishRevocations()

        let active = try await server(account) { client throws(ServerError) in try await client.confirm(id) }
        try stored {
            let before = accounts.people[id]
            // They had agreed and then stopped: the time starts again. During my own pause only this answer tells.
            let wasInterrupted = before?.hasAgreed == true && (before?.status == nil || !active)
            var person = Person(card: card, since: wasInterrupted ? .now : before?.since ?? .now)
            if let before {
                person.lastCounter = before.lastCounter
                person.last = before.last
            }
            if active {
                person.status = before?.status ?? Snapshot.Status(state: .active, since: 0)
                person.hasAgreed = true
            }
            try accounts.people.put(person)
        }
        return active
    }

    /// The code to show, with a new invite inside.
    public func myCode() async throws(PairingProblem) -> PairingCode {
        let account = try registered()
        let invite = try await server(account) { client throws(ServerError) in try await client.newInvite() }
        guard let card = PersonCard(contact: account.identity.contact, name: account.name, platform: .ios) else { throw .storage }
        return .person(server: account.server, invite: invite, card: card)
    }

    /// True when both of us have confirmed. The positions say it too, but not while
    /// this phone is paused or without the permission.
    public func hasAgreed(_ id: DeviceID) async throws(PairingProblem) -> Bool {
        let account = try registered()
        let shares = try await server(account) { client throws(ServerError) in try await client.shares() }
        return shares.contains { $0.id == id && $0.confirmedByMe && $0.confirmedByPeer }
    }

    /// From this moment nothing more is sent to them. They can still see the last
    /// position until `finishRevocations` succeeds.
    public func leave(_ id: DeviceID) throws(PairingProblem) {
        try stored { try accounts.people.revoke(id) }
    }

    public func revoke(_ id: DeviceID) async throws(PairingProblem) {
        try leave(id)
        try await finishRevocations()
    }

    /// Tells the server about everybody removed so far.
    public func finishRevocations() async throws(PairingProblem) {
        // Loading the account also opens the people file.
        guard let account = try account() else { return }
        let waiting = accounts.people.revoked
        guard !waiting.isEmpty else { return }
        guard account.isRegistered else { throw .notRegistered }
        for id in waiting {
            do {
                try await server(account) { client throws(ServerError) in try await client.removeShare(id) }
            } catch .unknownPhone {
                // Already gone.
            }
            try stored { try accounts.people.forget(id) }
        }
    }

    /// A server may still know a phone that is no longer used, and its last positions.
    public var hasPrevious: Bool { !accounts.previous.isEmpty }

    /// A phone installed again is somebody new for the server: the old one is
    /// deleted there, as soon as the server answers.
    public func deletePrevious() async {
        for account in accounts.previous {
            do {
                try await ServerClient(server: account.server, token: account.token, transport: transport).deleteDevice()
            } catch .unauthorized {
                // Already gone.
            } catch {
                continue
            }
            accounts.forgetPrevious(account.identity.id)
        }
    }

    // MARK: Steps

    private func account() throws(PairingProblem) -> Account? {
        switch accounts.load() {
        case .ready(let account): return account
        case .new: return nil
        case .locked: throw .storage
        }
    }

    private func registered() throws(PairingProblem) -> Account {
        guard let account = try account(), account.isRegistered else { throw .notRegistered }
        return account
    }

    /// Identity and token are stored before the request and stay the same when it
    /// is repeated: the server then recognises a registration whose answer was lost.
    private func register(
        _ known: Account?, _ address: ServerAddress, _ invite: Secret, _ name: String
    ) async throws(PairingProblem) {
        var known = known
        if let account = known, account.server != address {
            // Never registered there, or forgotten by that server: nothing to keep.
            guard accounts.people.all.isEmpty else { throw .otherServer }
            try stored { try accounts.erase() }
            known = nil
        }
        let account = try stored { try known ?? accounts.create(server: address, name: name) }
        do {
            try await ServerClient(server: address, token: account.token, transport: transport)
                .register(account.identity.id, invite: invite)
        } catch .invalidInvite {
            throw .inviteExpired
        } catch {
            throw .server(error)
        }
        try stored {
            try accounts.change {
                $0.isRegistered = true
                $0.name = name
            }
        }
    }

    private func server<Value: Sendable>(
        _ account: Account, _ call: (ServerClient) async throws(ServerError) -> Value
    ) async throws(PairingProblem) -> Value {
        do {
            return try await call(ServerClient(server: account.server, token: account.token, transport: transport))
        } catch .unauthorized {
            try stored { try accounts.change { $0.isRegistered = false } }
            throw .notRegistered
        } catch .notFound {
            throw .unknownPhone
        } catch {
            throw .server(error)
        }
    }

    private func stored<Value>(_ work: () throws -> Value) throws(PairingProblem) -> Value {
        do { return try work() } catch { throw .storage }
    }
}
