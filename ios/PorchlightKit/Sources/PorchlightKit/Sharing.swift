import EngineCore
import Foundation
import SealedMessage

public enum PauseLength: CaseIterable, Sendable {
    case hour, untilTomorrow, untilResumed

    /// Tomorrow begins at eight. Before four in the morning it is still the same
    /// night, so the next eight o'clock is the one that is meant.
    public func end(from now: Date, calendar: Calendar = .current) -> Date {
        switch self {
        case .hour: now + 3_600
        case .untilTomorrow:
            calendar.nextDate(after: now + 4 * 3_600, matching: DateComponents(hour: 8), matchingPolicy: .nextTime)
                ?? now + 24 * 3_600
        case .untilResumed: .distantFuture
        }
    }
}

public struct SendReport: Sendable {
    public enum Kind: Equatable, Sendable { case position(SendReason), status(SharingState) }
    public let kind: Kind
    public let error: ServerError?
    public let milliseconds: Int
}

/// The only way out of the phone. It compares what the person wants with what
/// the server was last told, and sends whatever closes the gap: first the state,
/// then at most one position, the most recent.
public actor Sharing {
    public struct Status: Equatable, Sendable {
        public var state = SharingState.active
        /// End of the pause; `.distantFuture` when it has none.
        public var pausedUntil: Date?
        /// Paused or blocked here, but the server does not know yet.
        public var mayStillBeVisible = false
        public var lastSentAt: Date?
        public var lastReason: SendReason?
        public var problem: Problem?
        /// They have not agreed, or have stopped sharing.
        public var notShared: Set<DeviceID> = []

        public init() {}
    }

    public enum Problem: Equatable, Sendable {
        case server(ServerError)
        /// The server does not know this phone: a new invite is needed.
        case notRegistered
        case storage
    }

    private enum Goal: Codable, Equatable {
        case active, blocked
        case paused(until: Date)

        var state: SharingState {
            switch self {
            case .active: .active
            case .blocked: .blocked
            case .paused: .paused
            }
        }
    }

    private struct Outgoing {
        let id: Int
        let fix: Fix
        let reason: SendReason
        let isMoving: Bool
        let battery: UInt8?
    }

    /// Survives the process, so that a pause the server never heard of is declared later.
    private struct Memory: Codable {
        /// What the server was last told. Nothing yet: it takes every new phone as active.
        var declared: Goal?
        var lastSentAt: Date?
        var lastReason: String?
        /// A position has left this phone, even if no answer came back: the server may have it. Nil means no.
        var hasTried: Bool?
    }

    private static let firstWait: TimeInterval = 30
    private static let longestWait: TimeInterval = 15 * 60
    private static let longestPause = 366 * 24 * 3_600

    private let accounts: AccountStore
    private let pause: PauseStore
    private let transport: Transport
    private let date: @Sendable () -> Date
    private let clock: @Sendable () -> TimeInterval
    private let report: @Sendable (SendReport) -> Void
    private let file: URL

    private var memory: Memory
    private var allowed: Bool
    private var pending: Outgoing?
    /// The last position sent, for whoever agrees later. Forgotten as soon as nothing is shared.
    private var latest: Outgoing?
    private var lastID = 0
    private var problem: Problem?
    private var notShared: Set<DeviceID> = []

    /// Grows when the person changes their mind.
    private var generation = 0
    private var flight: Task<[DeviceID], any Error>?
    private var turn: Task<Bool, Never>?
    private var failures = 0
    private var waitUntil: TimeInterval = -.infinity

    /// `clock` never goes back and counts while the phone sleeps.
    public init(
        accounts: AccountStore, pause: PauseStore, folder: URL, allowed: Bool = true,
        transport: @escaping Transport = ServerClient.network,
        date: @escaping @Sendable () -> Date = { .now },
        clock: @escaping @Sendable () -> TimeInterval,
        report: @escaping @Sendable (SendReport) -> Void = { _ in }
    ) {
        self.accounts = accounts
        self.pause = pause
        self.allowed = allowed
        self.transport = transport
        self.date = date
        self.clock = clock
        self.report = report
        file = folder.appending(path: "sharing.json")
        memory = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Memory.self, from: $0) } ?? Memory()
    }

    // MARK: What the person wants

    /// The pause is stored before anything else, and from then on no position
    /// leaves. False when the server could not be told yet.
    @discardableResult
    public func startPause(until end: Date) async throws -> Bool {
        try pause.setEnd(end)
        return await changedMind()
    }

    @discardableResult
    public func endPause() async throws -> Bool {
        try pause.setEnd(nil)
        return await changedMind()
    }

    /// Without the permission to read the position always, there is nothing to share.
    @discardableResult
    public func setAllowed(_ allowed: Bool) async -> Bool {
        guard allowed != self.allowed else { return true }
        self.allowed = allowed
        return await changedMind()
    }

    /// Replaces the position still waiting, if any.
    @discardableResult
    public func submit(_ fix: Fix, _ reason: SendReason, isMoving: Bool, battery: UInt8?) async -> Bool {
        lastID += 1
        pending = Outgoing(id: lastID, fix: fix, reason: reason, isMoving: isMoving, battery: battery)
        return await run()
    }

    /// People who share with me now. Whoever was left out of the last position, because
    /// they had not agreed yet, receives it: at home a new one could take hours.
    public func agreed(_ ids: Set<DeviceID>) async {
        guard let latest, !notShared.isDisjoint(with: ids) else { return }
        notShared.subtract(ids)
        if pending == nil { pending = latest }
        _ = await run()
    }

    /// The last position goes again, with its own age: something else in the message has changed.
    /// False when there is none.
    public func sendAgain() async -> Bool {
        guard let last = pending ?? latest, goal == .active else { return false }
        // With a number of its own: the same position may be travelling right now, as it was before the change.
        lastID += 1
        pending = Outgoing(id: lastID, fix: last.fix, reason: last.reason, isMoving: last.isMoving, battery: last.battery)
        _ = await run()
        return true
    }

    /// `now` skips the wait after a failure: the network is back, or somebody is looking.
    @discardableResult
    public func retry(now: Bool = false) async -> Bool {
        if now { waitUntil = -.infinity }
        return await run()
    }

    /// What the server believes about this phone. The phone is right.
    public func serverBelieves(_ status: Snapshot.Status) async {
        guard status.state != goal.state else { return }
        remember { $0.declared = status.state == .active ? .active : .blocked }
        _ = await run()
    }

    /// The account is gone, and with it what its server was told.
    public func forget() {
        (pending, latest, problem, notShared) = (nil, nil, nil, [])
        waitUntil = -.infinity
        failures = 0
        flight?.cancel()
        remember { $0 = Memory() }
    }

    public var status: Status {
        let goal = goal
        var status = Status()
        status.state = goal.state
        status.lastSentAt = memory.lastSentAt
        status.lastReason = memory.lastReason.flatMap(SendReason.init)
        status.problem = problem
        status.notShared = notShared
        if case .paused(let until) = goal { status.pausedUntil = until }
        let mayHaveArrived = memory.hasTried == true || memory.lastSentAt != nil
        status.mayStillBeVisible = goal != .active && memory.declared != goal && mayHaveArrived
        return status
    }

    // MARK: Closing the gap

    private var goal: Goal {
        if let end = pause.end, pauseActive(end: end, now: date()) { return .paused(until: end) }
        return allowed ? .active : .blocked
    }

    private func changedMind() async -> Bool {
        generation += 1
        waitUntil = -.infinity
        failures = 0
        flight?.cancel()
        return await run()
    }

    /// An actor lets other calls in while it waits, so the runs queue up here.
    private func run() async -> Bool {
        let previous = turn
        let task = Task {
            _ = await previous?.value
            return await work()
        }
        turn = task
        return await task.value
    }

    /// True when nothing is left to say.
    private func work() async -> Bool {
        var corrections = 0
        while true {
            let account: Account
            switch accounts.load() {
            case .ready(let found) where found.isRegistered: account = found
            case .ready: problem = .notRegistered; return false
            case .new: (pending, latest) = (nil, nil); return true
            case .locked: problem = .storage; return false
            }
            let goal = goal
            if goal != .active { (pending, latest) = (nil, nil) }
            let mustDeclare = goal == .active ? (memory.declared ?? .active) != .active : memory.declared != goal
            guard mustDeclare || pending != nil else { return true }
            guard clock() >= waitUntil else { return false }

            let startedWith = generation
            do {
                if mustDeclare {
                    try await declare(goal, account)
                } else if let item = pending {
                    try await send(item, account)
                }
                failures = 0
                problem = nil
            } catch {
                if generation != startedWith { continue }
                guard let error = error as? ServerError else { problem = .storage; return false }
                switch error {
                case .outOfOrder(let last) where corrections < 3:
                    corrections += 1
                    guard (try? accounts.nextOrder(after: last)) != nil else { problem = .storage; return false }
                case .notActive where corrections < 3:
                    corrections += 1
                    remember { $0.declared = .blocked }
                case .unauthorized:
                    try? accounts.change { $0.isRegistered = false }
                    remember { $0.declared = nil }
                    problem = .notRegistered
                    return false
                default:
                    problem = .server(error)
                    // The same request would be refused again: only a new position may differ.
                    if case .refused = error { pending = nil }
                    waitUntil = clock() + min(Self.longestWait, Self.firstWait * pow(2, Double(min(failures, 10))))
                    failures += 1
                    return false
                }
            }
        }
    }

    private func declare(_ goal: Goal, _ account: Account) async throws {
        let status: DeclaredStatus = switch goal {
        case .active: .active
        case .blocked: .blocked
        case .paused(.distantFuture): .paused(seconds: nil)
        case .paused(let until):
            .paused(seconds: Int(min(Double(Self.longestPause), max(1, until.timeIntervalSince(date()).rounded(.up)))))
        }
        let order = try accounts.nextOrder()
        _ = try await travel(.status(goal.state)) { client in
            try await client.declare(status, order: order)
            return []
        }
        remember { $0.declared = goal }
    }

    private func send(_ item: Outgoing, _ account: Account) async throws {
        let order = try accounts.nextOrder()
        let now = Int64(date().timeIntervalSince1970)
        var position = Position(
            isMoving: item.isMoving, battery: item.battery, counter: order,
            fixedAt: Int64(item.fix.at.timeIntervalSince1970), sentAt: now,
            latE7: Int32((item.fix.lat * 1e7).rounded()), lonE7: Int32((item.fix.lon * 1e7).rounded()),
            accuracyM: UInt32(min(1e6, max(0, item.fix.accuracyM.rounded(.up)))), figure: account.figure?.rawValue
        )
        position.fixedAt = min(position.fixedAt, now)
        var boxes: [DeviceID: Data] = [:]
        for person in accounts.people.all {
            boxes[person.id] = try? PositionMessage.seal(position, from: account.identity, to: person.card.contact)
        }
        if boxes.isEmpty {
            if pending?.id == item.id { pending = nil }
            return
        }
        if memory.hasTried != true { remember { $0.hasTried = true } }
        notShared = Set(try await travel(.position(item.reason)) { [boxes] client in try await client.send(boxes, order: order) })
        if pending?.id == item.id { pending = nil }
        latest = item
        remember {
            $0.lastSentAt = date()
            $0.lastReason = item.reason.rawValue
        }
    }

    private func travel(
        _ kind: SendReport.Kind, _ request: @escaping @Sendable (ServerClient) async throws -> [DeviceID]
    ) async throws -> [DeviceID] {
        guard case .ready(let account) = accounts.load() else { throw AccountError.noAccount }
        let client = ServerClient(server: account.server, token: account.token, transport: transport)
        let started = clock()
        let flight = Task { try await request(client) }
        self.flight = flight
        let result = await flight.result
        self.flight = nil
        var error: ServerError?
        if case .failure(let failure) = result { error = failure as? ServerError ?? .unreachable }
        report(SendReport(kind: kind, error: error, milliseconds: Int((clock() - started) * 1_000)))
        return try result.get()
    }

    private func remember(_ change: (inout Memory) -> Void) {
        change(&memory)
        // Read back also before the first unlock: it holds times, never places.
        try? JSONEncoder().encode(memory).write(to: file, options: [.atomic, .noFileProtection])
    }
}
