import Foundation

/// What is known about somebody at one moment. Every date is on the clock of
/// this phone, and is obtained from an age: clocks of different phones, and of
/// the server, are never compared.
public enum Presence: Equatable, Sendable {
    /// They have not agreed yet: they still have to read my code.
    case notAgreed
    /// They agreed, and then stopped.
    case stopped
    /// Without the time of the server nobody can say how old the last signal is.
    case undated
    /// Sharing, but nothing has arrived yet.
    case waiting
    case live(seen: Date)
    /// Too old to say where they are now.
    case silent(seen: Date)
    case paused(since: Date, until: Date?)
    /// The pause is over, but their phone has not said anything since.
    case pauseEnded(at: Date)
    /// Their phone does not have the permission to read its position.
    case blocked(since: Date)

    /// When the last position was taken.
    public var seen: Date? {
        switch self {
        case .live(let seen), .silent(let seen): seen
        default: nil
        }
    }

    public var isLive: Bool { if case .live = self { true } else { false } }
}

extension Presence {
    static let silenceMoving: Int64 = 30 * 60
    /// A still iPhone and one that is switched off look the same for a long time.
    static func silenceStill(_ platform: Platform) -> Int64 {
        switch platform {
        case .ios: 12 * 3_600
        case .android: 2 * 3_600
        }
    }

    /// `serverNow` is the time of the server at this moment, `now` the same moment on this phone.
    init(_ person: Person, serverNow: Int64?, now: Date) {
        guard let status = person.status else {
            self = person.hasAgreed ? .stopped : .notAgreed
            return
        }
        if status.state == .active, person.last == nil { self = .waiting; return }
        guard let serverNow else { self = .undated; return }
        func here(_ moment: Int64) -> Date { now.addingTimeInterval(-TimeInterval(gap(from: moment, to: serverNow))) }

        switch status.state {
        case .blocked:
            self = .blocked(since: here(status.since))
        case .paused:
            if let until = status.until, until <= serverNow {
                self = .pauseEnded(at: here(until))
            } else {
                let end = status.until.map { now.addingTimeInterval(TimeInterval(gap(from: serverNow, to: $0))) }
                self = .paused(since: here(status.since), until: end)
            }
        case .active:
            guard let last = person.last else { self = .waiting; return }
            let age = last.age(serverNow: serverNow)
            let seen = now.addingTimeInterval(-TimeInterval(age))
            let limit = last.position.isMoving ? Self.silenceMoving : Self.silenceStill(person.card.platform)
            self = age < limit ? .live(seen: seen) : .silent(seen: seen)
        }
    }
}

extension Received {
    /// Seconds since the position was taken: the first part is measured by the
    /// server, the second by the phone that sent it.
    func age(serverNow: Int64) -> Int64 {
        gap(from: receivedAt, to: serverNow) + gap(from: position.fixedAt, to: position.sentAt)
    }
}

/// Seconds from one moment to a later one: never negative, and ten years at most.
/// The numbers come from other phones, and nonsense must not stop this one.
private func gap(from start: Int64, to end: Int64) -> Int64 {
    guard end > start else { return 0 }
    let (seconds, isTooFar) = end.subtractingReportingOverflow(start)
    let longest: Int64 = 10 * 366 * 24 * 3_600
    return isTooFar ? longest : min(seconds, longest)
}
