import Foundation
import SealedMessage
import Synchronization

/// Reads the positions of the others and keeps the last good one of each.
public final class Inbox: Sendable {
    /// The time of the server, carried forward from the last answer.
    private struct Anchor: Codable {
        var server: Int64
        var date: Date
        /// Only valid in the process that wrote it.
        var clock: TimeInterval?
    }

    private struct State {
        var anchor: Anchor?
        var unreadable: [DeviceID: MessageError] = [:]
    }

    private let accounts: AccountStore
    private let transport: Transport
    private let date: @Sendable () -> Date
    private let clock: @Sendable () -> TimeInterval
    private let file: URL
    private let state: Mutex<State>

    /// `clock` never goes back and counts while the phone sleeps.
    public init(
        accounts: AccountStore, folder: URL, transport: @escaping Transport = ServerClient.network,
        date: @escaping @Sendable () -> Date = { .now }, clock: @escaping @Sendable () -> TimeInterval
    ) {
        self.accounts = accounts
        self.transport = transport
        self.date = date
        self.clock = clock
        file = folder.appending(path: "server-time.json")
        var anchor = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Anchor.self, from: $0) }
        anchor?.clock = nil
        state = Mutex(State(anchor: anchor))
    }

    /// Returns what the server believes about this phone.
    @discardableResult
    public func refresh() async throws(PairingProblem) -> Snapshot.Status {
        guard case .ready(let account) = accounts.load() else { throw .storage }
        guard account.isRegistered else { throw .notRegistered }
        let snapshot: Snapshot
        // Measured before asking: a slow answer makes positions older, never newer.
        let asked = Anchor(server: 0, date: date(), clock: clock())
        do {
            snapshot = try await ServerClient(server: account.server, token: account.token, transport: transport).positions()
        } catch .unauthorized {
            try? accounts.change { $0.isRegistered = false }
            throw .notRegistered
        } catch {
            throw .server(error)
        }
        let anchor = Anchor(server: snapshot.now, date: asked.date, clock: asked.clock)
        do {
            try state.withLock { state in
                // Two readings can overtake each other: the one asked last wins.
                if let previous = state.anchor?.clock, previous > asked.clock! { return }
                state.anchor = anchor
                // Read back also before the first unlock: it holds times, never places.
                try? JSONEncoder().encode(anchor).write(to: file, options: [.atomic, .noFileProtection])
                // While this phone is paused the server does not say anything about the others.
                guard snapshot.me.state == .active else { return }
                for person in accounts.people.all {
                    let peer = snapshot.peers.first { $0.id == person.id }
                    state.unreadable[person.id] = try update(person, peer, account.identity)
                }
            }
        } catch {
            throw .storage
        }
        return snapshot.me
    }

    /// Returns what is wrong with the box, if anything.
    private func update(_ person: Person, _ peer: Snapshot.Peer?, _ me: Identity) throws -> MessageError? {
        var next = person
        next.status = peer?.status
        next.hasAgreed = person.hasAgreed || peer != nil
        // They had stopped, and agree again: the answer to the new pairing may have been lost.
        if person.hasAgreed, person.status == nil, peer != nil { next.since = date() }
        var problem: MessageError?
        if let peer, peer.status.state == .active {
            if let box = peer.box, let receivedAt = peer.receivedAt {
                do {
                    let position = try PositionMessage.open(box, from: person.card.contact, to: me, after: person.lastCounter)
                    next.last = Received(position: position, receivedAt: receivedAt)
                    next.lastCounter = position.counter
                    next.figureNumber = position.figure
                } catch {
                    // Already read, usually. The old one stays, with its own age.
                    if error != .replayed { problem = error }
                }
            } else if let last = person.last, peer.status.since >= last.receivedAt {
                // They were paused in the meantime: that position is withdrawn.
                next.last = nil
            }
        } else {
            next.last = nil
        }
        if next != person {
            try accounts.people.change(person.id) { [next] in
                $0.since = next.since
                $0.status = next.status
                $0.hasAgreed = next.hasAgreed
                $0.last = next.last
                $0.lastCounter = next.lastCounter
                $0.figureNumber = next.figureNumber
            }
        }
        return problem
    }

    /// `.unsupported` means that this app is too old to read them.
    public func problem(with id: DeviceID) -> MessageError? { state.withLock { $0.unreadable[id] } }

    /// What to say about somebody now.
    public func presence(of person: Person) -> Presence {
        let now = date()
        guard let anchor = state.withLock({ $0.anchor }) else { return Presence(person, serverNow: nil, now: now) }
        let elapsed = anchor.clock.map { clock() - $0 } ?? now.timeIntervalSince(anchor.date)
        // Less than nothing has passed: somebody moved the clock back. iOS itself corrects it by a few seconds.
        guard elapsed > -60 else { return Presence(person, serverNow: nil, now: now) }
        let (serverNow, isTooFar) = anchor.server.addingReportingOverflow(Int64(max(0, elapsed)))
        return Presence(person, serverNow: isTooFar ? .max : serverNow, now: now)
    }
}
