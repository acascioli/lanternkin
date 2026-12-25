import Foundation
import SealedMessage

/// What the server did with the request for a fresh position of one person.
public struct AskAnswer: Equatable, Sendable {
    public enum Result: String, Sendable {
        /// Handed to Apple, not yet to the phone.
        case sent
        /// Somebody asked a short while ago: that request still counts.
        case recent
        case unavailable, failed
    }

    public let id: DeviceID
    public let result: Result
    /// When the last request left, by the clock of the server.
    public let askedAt: Int64?
}

/// The requests made to one person, as the screen tells them. iOS never promises
/// an answer: the words can only say what was asked, and when.
public struct Asking: Equatable, Sendable {
    public enum Step: Equatable, Sendable {
        case ready, travelling
        case waiting(since: Date)
        case unanswered(since: Date)
        case alerted(at: Date)
        /// They answered the last request: until then the server passes on no other.
        case answered(until: Date)
    }

    public enum Problem: Equatable, Sendable {
        /// Their phone has an older version, or iOS gives it no requests.
        case unavailable
        /// Their phone does not show notifications.
        case alertsOff
        case failed
    }

    private struct Moment: Equatable {
        /// On the clock of this phone.
        let date: Date
        let server: Int64
    }

    static let patience: TimeInterval = 2 * 60
    /// The same limits as the server: before that, asking again would do nothing.
    static let askAgainAfter: TimeInterval = 20 * 60
    static let alertAgainAfter: TimeInterval = 30 * 60

    public private(set) var problem: Problem?
    private var asked: Moment?
    private var alerted: Moment?
    private var answeredUntil: Date?
    private var isTravelling = false

    public init() {}

    public mutating func begin() {
        isTravelling = true
        problem = nil
        answeredUntil = nil
    }

    /// The request never reached the server, or its answer was lost.
    public mutating func failed() {
        isTravelling = false
        problem = .failed
    }

    /// `last` is the position already here.
    public mutating func took(_ answer: AskAnswer, isAlert: Bool, last: Received? = nil, serverNow: Int64, now: Date) {
        isTravelling = false
        switch answer.result {
        case .sent, .recent:
            problem = nil
            let server = answer.askedAt ?? serverNow
            // The numbers come from outside: a day is already more than the server ever says.
            let (seconds, isTooFar) = serverNow.subtractingReportingOverflow(server)
            let age = !isTooFar && (0...86_400).contains(seconds) ? seconds : 0
            let moment = Moment(date: now.addingTimeInterval(-TimeInterval(age)), server: server)
            if isAlert {
                alerted = moment
            } else if let last, answer.result == .recent, last.receivedAt >= server {
                asked = nil
                answeredUntil = moment.date + Self.askAgainAfter
            } else {
                asked = moment
            }
        case .unavailable: problem = isAlert ? .alertsOff : .unavailable
        case .failed: problem = .failed
        }
    }

    public func step(now: Date) -> Step {
        if isTravelling { return .travelling }
        if let alerted, now.timeIntervalSince(alerted.date) < Self.alertAgainAfter { return .alerted(at: alerted.date) }
        if let answeredUntil, now < answeredUntil { return .answered(until: answeredUntil) }
        guard let asked else { return .ready }
        let elapsed = now.timeIntervalSince(asked.date)
        if elapsed < Self.patience { return .waiting(since: asked.date) }
        return elapsed < Self.askAgainAfter ? .unanswered(since: asked.date) : .ready
    }

    /// A request really left, and its answer has still to come.
    public func isPending(now: Date) -> Bool {
        guard problem == nil else { return false }
        return switch step(now: now) {
        case .waiting, .unanswered, .alerted: true
        case .ready, .travelling, .answered: false
        }
    }

    /// Both times are of the server. The time of the position itself would not do: iOS can
    /// hand over one read a few seconds before the request.
    public func isAnswered(by last: Received?) -> Bool {
        guard let asked, let last else { return false }
        return last.receivedAt >= asked.server
    }
}

extension Presence {
    static let oldMoving: TimeInterval = 5 * 60
    static let oldStill: TimeInterval = 15 * 60

    /// Somebody who is paused or does not share is asked nothing.
    public var canBeAsked: Bool {
        switch self {
        case .live, .silent, .waiting: true
        default: false
        }
    }

    /// Old enough to be asked again when the map is opened, without anybody pressing anything.
    public func isWorthAsking(isMoving: Bool, now: Date) -> Bool {
        guard let seen else { return canBeAsked }
        return now.timeIntervalSince(seen) >= (isMoving ? Self.oldMoving : Self.oldStill)
    }
}

/// How often this phone answers, whatever the server says: a server gone wrong must not
/// empty the battery.
public final class AskLimit: Sendable {
    private static let gap: TimeInterval = 10 * 60
    private let file: URL

    public init(folder: URL) { file = folder.appending(path: "answered") }

    public func erase() { try? FileManager.default.removeItem(at: file) }

    /// True when this request can be answered, and then the next ones have to wait.
    public func take(now: Date = .now) -> Bool {
        if let text = try? String(contentsOf: file, encoding: .utf8), let last = TimeInterval(text) {
            let elapsed = now.timeIntervalSince1970 - last
            if elapsed >= 0, elapsed < Self.gap { return false }
        }
        // Read back also before the first unlock.
        try? Data("\(now.timeIntervalSince1970)".utf8).write(to: file, options: [.atomic, .noFileProtection])
        return true
    }
}

extension DeviceID {
    /// What the administrator of the server types to remove a lost phone.
    public var code: String { String(hex.prefix(8)) }
}
