import Foundation

public enum EngineState: String, Sendable { case still, moving, paused, blocked }

public enum SendReason: String, Sendable { case start, departure, moving, arrival, heartbeat }

public enum WakeCause: String, Sendable { case significantChange, visit, zoneExit, launch }

public struct Fix: Equatable, Sendable {
    public var lat, lon, accuracyM: Double
    /// When the phone was there, by its own clock.
    public var at: Date

    public init(lat: Double, lon: Double, accuracyM: Double, at: Date) {
        self.lat = lat
        self.lon = lon
        self.accuracyM = accuracyM
        self.at = at
    }
}

public enum EngineEvent: Sendable {
    case woke(WakeCause)
    case fix(Fix)
    /// iOS sees the phone standing still: it stops the updates and may suspend the app.
    case stationary
    /// Arrives every minute while the app is awake.
    case tick
    case pauseStarted
    case pauseEnded
    case permission(always: Bool)
    /// iOS granted a moment in the background: say that the phone is still there.
    case heartbeat
    case lowPower(Bool)
}

/// What the shell must keep switched on.
public struct SensingPlan: Equatable, Sendable {
    /// Continuous location updates.
    public var continuous: Bool
    /// Significant changes and visits.
    public var monitors: Bool
    /// Centre of the zone whose exit wakes the app.
    public var zone: Fix?

    public init(continuous: Bool, monitors: Bool, zone: Fix?) {
        self.continuous = continuous
        self.monitors = monitors
        self.zone = zone
    }
}

public struct Outcome: Equatable, Sendable {
    public var state: EngineState
    public var plan: SensingPlan
    public var send: SendReason?
    /// The position to send, present exactly when `send` is.
    public var fix: Fix?
    public var probeNow: Bool
}

/// Distances in metres, times in seconds.
public struct Thresholds: Sendable {
    public var displacementM: Double = 75
    public var stillAfter: TimeInterval = 5 * 60
    /// Longer silence than this, with a tick every minute, means that the app was suspended.
    public var suspendedAfter: TimeInterval = 5 * 60
    public var sendEvery: TimeInterval = 2 * 60
    public var sendEveryM: Double = 250
    /// On a motorway 250 m pass in seven seconds.
    public var sendAtMostEvery: TimeInterval = 30
    public var sendEveryInLowPower: TimeInterval = 5 * 60
    /// A less accurate position is sent only when nothing better says where the phone is.
    public var poorAboveM: Double = 200
    public var zoneRadiusM: Double = 200

    public init() {}
}
