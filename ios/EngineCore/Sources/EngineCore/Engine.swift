import Foundation

/// The only place that decides whether the phone is moving. It makes no system
/// calls: events go in, and the outcome says what to switch on and what to send.
/// Times are seconds from a clock that never goes back.
public struct Engine: Sendable {
    public let thresholds: Thresholds

    private var paused = false
    private var allowed = true
    private var moving = false
    private var lowPower = false

    /// Last place reached by a real displacement, and when.
    private var reference: Fix?
    private var referenceAt: TimeInterval = 0

    private var departurePending = false
    private var heartbeatPending = false
    /// Last position worth sending received during the current movement.
    private var lastFix: Fix?

    private var lastEventAt: TimeInterval = 0

    private var lastSent: Fix?
    private var lastSentAt: TimeInterval = 0

    public init(thresholds: Thresholds = .init()) {
        self.thresholds = thresholds
    }

    public mutating func apply(_ event: EngineEvent, at now: TimeInterval) -> Outcome {
        var send: SendReason?
        var probe = false
        if isActive, moving, now - lastEventAt > thresholds.suspendedAfter {
            // Suspended while moving, and awake again: iOS resumes the app because the
            // phone moves, so the silence was the stop and this is a new departure.
            startMoving(now)
            departurePending = true
            probe = true
        }
        lastEventAt = now
        switch event {
        case .pauseStarted:
            reset()
            paused = true
        case .pauseEnded:
            if paused {
                paused = false
                probe = allowed
            }
        case .permission(let always):
            if always != allowed {
                reset()
                allowed = always
                probe = isActive
            }
        case .woke(let cause):
            guard isActive else { break }
            if cause == .launch {
                probe = true
            } else if !moving {
                startMoving(now)
                departurePending = true
                probe = true
            }
        case .fix(let fix):
            if isActive { send = moving ? whileMoving(now, fix) : whileStill(now, fix) }
        case .stationary:
            if isActive, moving {
                if let fix = lastFix { send = settle(now, fix) } else { probe = true }
            }
        case .tick:
            if isActive, moving, hasSettled(now) { send = settle(now, lastFix) }
        case .heartbeat:
            if isActive, !moving {
                heartbeatPending = true
                probe = true
            }
        case .lowPower(let on):
            lowPower = on
        }
        return Outcome(state: state, plan: plan, send: send, fix: send == nil ? nil : lastSent, probeNow: probe)
    }

    private var isActive: Bool { allowed && !paused }

    private var state: EngineState {
        if paused { return .paused }
        if !allowed { return .blocked }
        return moving ? .moving : .still
    }

    private var plan: SensingPlan {
        switch state {
        case .blocked: SensingPlan(continuous: false, monitors: false, zone: nil)
        case .paused: SensingPlan(continuous: false, monitors: true, zone: nil)
        case .still: SensingPlan(continuous: false, monitors: true, zone: reference)
        case .moving: SensingPlan(continuous: true, monitors: true, zone: nil)
        }
    }

    private mutating func whileStill(_ now: TimeInterval, _ fix: Fix) -> SendReason? {
        guard let anchor = reference else {
            setReference(now, fix)
            return sent(.start, now, fix)
        }
        guard isDisplaced(from: anchor, to: fix) else {
            // The others are looking at a wide circle, and a departure would be measured from it.
            if isPoor(anchor), !isPoor(fix) {
                heartbeatPending = false
                setReference(now, fix)
                return sent(.start, now, fix)
            }
            // A periodic signal may have left with a poor position too.
            guard heartbeatPending || lastSent.map(isPoor) == true && !isPoor(fix) else { return nil }
            heartbeatPending = false
            return sent(.heartbeat, now, fix)
        }
        startMoving(now)
        setReference(now, fix)
        lastFix = fix
        return sent(.departure, now, fix)
    }

    private mutating func whileMoving(_ now: TimeInterval, _ fix: Fix) -> SendReason? {
        guard isWorthSending(fix) else { return hasSettled(now) ? settle(now, lastFix) : nil }
        lastFix = fix
        if let previous = reference, !isDisplaced(from: previous, to: fix) {
            if hasSettled(now) { return settle(now, fix) }
        } else {
            setReference(now, fix)
        }
        if departurePending {
            departurePending = false
            return sent(.departure, now, fix)
        }
        return isDue(now, fix) ? sent(.moving, now, fix) : nil
    }

    /// Right after a departure any position will do. Later a poor one must at
    /// least show a different place from the one the others already see.
    private func isWorthSending(_ fix: Fix) -> Bool {
        guard isPoor(fix), !departurePending, let last = lastSent else { return true }
        return isDisplaced(from: last, to: fix)
    }

    private func isDue(_ now: TimeInterval, _ fix: Fix) -> Bool {
        guard let last = lastSent else { return true }
        if isPoor(last), !isPoor(fix) { return true }
        let elapsed = now - lastSentAt
        if lowPower { return elapsed >= thresholds.sendEveryInLowPower }
        return elapsed >= thresholds.sendEvery
            || elapsed >= thresholds.sendAtMostEvery && distanceM(last, fix) >= thresholds.sendEveryM
    }

    private func isPoor(_ fix: Fix) -> Bool { fix.accuracyM > thresholds.poorAboveM }

    /// Ends the movement. Without any position there is nothing to send.
    private mutating func settle(_ now: TimeInterval, _ fix: Fix?) -> SendReason? {
        moving = false
        departurePending = false
        guard let fix else { return nil }
        setReference(now, fix)
        return sent(.arrival, now, fix)
    }

    private mutating func startMoving(_ now: TimeInterval) {
        moving = true
        referenceAt = now
        departurePending = false
        heartbeatPending = false
        lastFix = nil
    }

    private mutating func setReference(_ now: TimeInterval, _ fix: Fix) {
        reference = fix
        referenceAt = now
    }

    private mutating func sent(_ reason: SendReason, _ now: TimeInterval, _ fix: Fix) -> SendReason {
        lastSent = fix
        lastSentAt = now
        return reason
    }

    private func isDisplaced(from a: Fix, to b: Fix) -> Bool {
        distanceM(a, b) > max(thresholds.displacementM, a.accuracyM + b.accuracyM)
    }

    private func hasSettled(_ now: TimeInterval) -> Bool {
        now - referenceAt >= thresholds.stillAfter
    }

    private mutating func reset() {
        moving = false
        departurePending = false
        heartbeatPending = false
        reference = nil
        lastFix = nil
        lastSent = nil
    }
}
