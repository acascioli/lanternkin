import Foundation
import Synchronization

extension ServerError {
    /// The server does not answer, or does not work. Any other error is an answer.
    public var meansStopped: Bool {
        switch self {
        case .unreachable, .broken: true
        default: false
        }
    }
}

/// Notices that the server has not answered for hours. It counts only the attempts
/// made while the phone has a network.
public final class OutageWatch: Sendable {
    private struct Record: Codable {
        var since: Date
        var last: Date?
        var attempts = 0
        var isTold = false
    }

    private static let longEnough: TimeInterval = 6 * 3_600
    /// Fewer could all have met a bad network.
    private static let enough = 3
    /// With the app open there is an attempt every few seconds: together they count as one.
    private static let countEvery: TimeInterval = 30 * 60

    private let file: URL
    private let turn = Mutex(())

    public init(folder: URL) { file = folder.appending(path: "outage.json") }

    /// Returns when it began, if it is time to say so. It keeps returning it until `told`.
    public func failed(now: Date = .now) -> Date? {
        turn.withLock { _ in
            var record = read().flatMap { $0.since <= now ? $0 : nil } ?? Record(since: now)
            if record.last.map({ now.timeIntervalSince($0) >= Self.countEvery }) ?? true {
                record.attempts += 1
                record.last = now
                write(record)
            }
            guard !record.isTold, record.attempts >= Self.enough, now.timeIntervalSince(record.since) >= Self.longEnough else { return nil }
            return record.since
        }
    }

    public func told() {
        turn.withLock { _ in
            guard var record = read() else { return }
            record.isTold = true
            write(record)
        }
    }

    /// True when it ends an outage.
    @discardableResult
    public func worked() -> Bool {
        turn.withLock { _ in (try? FileManager.default.removeItem(at: file)) != nil }
    }

    private func read() -> Record? {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Record.self, from: $0) }
    }

    /// Read back also before the first unlock: it holds times, never places.
    private func write(_ record: Record) {
        try? JSONEncoder().encode(record).write(to: file, options: [.atomic, .noFileProtection])
    }
}

/// When Porchlight asks again for Face ID. Times are of a clock that never goes back.
public enum LockRule {
    static let grace: TimeInterval = 60

    /// Without the time it was left, the app has just started.
    public static func mustAsk(leftAt: TimeInterval?, now: TimeInterval) -> Bool {
        guard let leftAt else { return true }
        return now - leftAt >= grace
    }
}
