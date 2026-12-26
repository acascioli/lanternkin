import CoreLocation
import EngineCore
import Observation
import PorchlightKit
import UIKit

/// Connects the engine to the sensors of the phone. It decides nothing: it
/// reports what happens to the engine, and switches on what the engine asks for.
@MainActor @Observable
final class LocationController: NSObject {
    private(set) var state = EngineState.still
    private(set) var authorization = CLAuthorizationStatus.notDetermined
    private(set) var isPrecise = true
    /// iOS asks for "always" only once in the life of an installation.
    private(set) var hasAskedAlways: Bool
    /// My last position, for the map. It stays on this phone.
    private(set) var myFix: Fix?
    /// It may no longer be where I am.
    private(set) var isMyFixOld = false
    /// False without an account: there is nobody to tell where this phone is, so no sensor works.
    var isNeeded = false {
        didSet {
            guard isNeeded != oldValue else { return }
            if !isNeeded { myFix = nil }
            if hasStarted { permissionChanged("account") }
        }
    }
    /// The map is on screen: my position is followed even when the phone is still.
    var isMapOpen = false { didSet { if isMapOpen != oldValue { followOnMap() } } }

    /// Where the phone points, only while the map is open. It stays on this phone.
    @ObservationIgnored let compass = Compass()

    @ObservationIgnored let journal: Journal
    @ObservationIgnored let gpsToday: DayMeter
    /// Sends a position, and returns when the attempt is over.
    @ObservationIgnored var send: ((Fix, SendReason, _ isMoving: Bool) async -> Void)?
    /// Called at every event, before the engine hears of it.
    @ObservationIgnored var beforeEvent: (() -> Void)?
    /// Called when iOS wakes the app, with a little time to finish what was left.
    @ObservationIgnored var onWake: (() async -> Void)?

    @ObservationIgnored private var engine = Engine()
    @ObservationIgnored private var hasStarted = false

    /// Separate managers, because all of them report through the same delegate
    /// method and stopping one kind of updates would cancel the others.
    @ObservationIgnored private let monitors = CLLocationManager()
    @ObservationIgnored private let continuous = CLLocationManager()
    @ObservationIgnored private let single = CLLocationManager()
    @ObservationIgnored private let onMap = CLLocationManager()
    @ObservationIgnored private var service: CLServiceSession?
    @ObservationIgnored private var continuousSince: TimeInterval?
    @ObservationIgnored private var isFollowingOnMap = false
    @ObservationIgnored private var monitorsRunning = false
    @ObservationIgnored private var probeHold: BackgroundHold?
    @ObservationIgnored private var lastFixLine: TimeInterval = -.infinity

    @ObservationIgnored private var zoneMonitor: CLMonitor?
    @ObservationIgnored private var zoneWork: Task<Void, Never>?
    @ObservationIgnored private var zone: Fix?
    @ObservationIgnored private var isWatchingZone = false
    /// False until this run has changed the zone left by the previous one.
    @ObservationIgnored private var zoneIsOurs = false

    @ObservationIgnored private var launchedForLocation = false
    /// Starting the monitors reports the last known place at once: that is not a wake-up.
    @ObservationIgnored private var firstChangeIsOld = false
    /// Stays out of the backups: on another phone the question can be asked again.
    @ObservationIgnored private let askedAlways: URL

    init(folder: URL) {
        journal = Journal(folder: folder)
        gpsToday = DayMeter(folder: folder)
        askedAlways = folder.appending(path: "asked-always")
        hasAskedAlways = FileManager.default.fileExists(atPath: askedAlways.path)
        super.init()
        authorization = monitors.authorizationStatus
    }

    func start(forLocation: Bool, paused: Bool) {
        UIDevice.current.isBatteryMonitoringEnabled = true
        hasStarted = true
        launchedForLocation = forLocation
        for manager in [monitors, continuous, single, onMap] {
            manager.delegate = self
            manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        }
        isPrecise = monitors.accuracyAuthorization == .fullAccuracy
        if paused { _ = engine.apply(.pauseStarted, at: Self.now) }
        _ = engine.apply(.permission(always: worksAlways), at: Self.now)
        _ = engine.apply(.lowPower(ProcessInfo.processInfo.isLowPowerModeEnabled), at: Self.now)
        renewServiceSession()
        watchZone()
        handle(.woke(.launch), "wake", [
            (.cause, WakeCause.launch.rawValue), (.reason, forLocation ? "LOCATION" : "OTHER"),
        ])
        Task { [weak self] in
            while true {
                try? await Task.sleep(for: .seconds(60))
                self?.countGps()
                self?.checkPermission()
                self?.handle(.tick, "check")
            }
        }
        Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: .NSProcessInfoPowerStateDidChange).map({ _ in }) {
                self?.handle(.lowPower(ProcessInfo.processInfo.isLowPowerModeEnabled), "power")
            }
        }
    }

    /// First "while using", then "always". iOS asks each only once: afterwards the choice is in Settings.
    func askNextPermission() {
        switch authorization {
        case .notDetermined:
            monitors.requestWhenInUseAuthorization()
        case .authorizedWhenInUse where !hasAskedAlways:
            hasAskedAlways = true
            try? Data().write(to: askedAlways)
            monitors.requestAlwaysAuthorization()
        default:
            openSettings()
        }
    }

    /// Counts also while the phone sleeps, and ignores changes of the clock.
    nonisolated static var now: TimeInterval { TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 }

    // MARK: Engine

    func handle(_ event: EngineEvent, _ type: String, _ detail: [(DetailKey, String)] = []) {
        beforeEvent?()
        apply(event, type, detail)
        if case .woke = event, let onWake {
            let hold = BackgroundHold("wake")
            Task {
                await onWake()
                hold.end()
            }
        }
    }

    /// Does not go through `beforeEvent`, which is where a pause is found to be over.
    func pauseChanged(isPaused: Bool) { apply(isPaused ? .pauseStarted : .pauseEnded, "state") }

    private func apply(_ event: EngineEvent, _ type: String, _ detail: [(DetailKey, String)] = []) {
        let now = Self.now
        let before = state
        let outcome = engine.apply(event, at: now)
        state = outcome.state
        if state == .still, before != .still { checkMyFix(hasJustStopped: true) }

        // Updates can arrive every second: a line every 30 s is enough, unless something changed.
        if type != "fix" || outcome.send != nil || state != before || now - lastFixLine >= 30 {
            if type == "fix" { lastFixLine = now }
            record(type, detail)
        }
        if type != "state", state != before { record("state") }

        reconcile(outcome.plan)
        // Also with the continuous updates on: one position must come out of every wake-up.
        if outcome.probeNow { probe() }
        if let reason = outcome.send, let fix = outcome.fix, let send {
            let hold = BackgroundHold("send")
            let isMoving = outcome.state == .moving
            Task {
                await send(fix, reason, isMoving)
                hold.end()
            }
        }
    }

    private func reconcile(_ plan: SensingPlan) {
        if plan.monitors != monitorsRunning {
            monitorsRunning = plan.monitors
            if plan.monitors {
                firstChangeIsOld = !launchedForLocation
                launchedForLocation = false
                monitors.startMonitoringSignificantLocationChanges()
                monitors.startMonitoringVisits()
            } else {
                monitors.stopMonitoringSignificantLocationChanges()
                monitors.stopMonitoringVisits()
            }
        }
        setContinuous(plan.continuous)
        // Just launched: the zone of the previous run stays, it may be what woke the app.
        if plan.zone != nil || state != .still { setZone(plan.zone) }
    }

    private func setContinuous(_ on: Bool) {
        guard on != (continuousSince != nil) else { return }
        if on {
            continuousSince = Self.now
            continuous.pausesLocationUpdatesAutomatically = false
            continuous.allowsBackgroundLocationUpdates = true
            continuous.startUpdatingLocation()
        } else {
            countGps()
            continuousSince = nil
            continuous.stopUpdatingLocation()
            continuous.allowsBackgroundLocationUpdates = false
        }
        record("gps", [(.ok, "\(on)")])
    }

    private func countGps() {
        guard let since = continuousSince else { return }
        gpsToday.add(Self.now - since)
        continuousSince = Self.now
    }

    private func followOnMap() {
        let isOn = isMapOpen && isAllowed && isNeeded
        guard isOn != isFollowingOnMap else { return }
        isFollowingOnMap = isOn
        if isOn {
            onMap.startUpdatingLocation()
            onMap.headingFilter = 2
            onMap.startUpdatingHeading()
        } else {
            onMap.stopUpdatingLocation()
            onMap.stopUpdatingHeading()
            compass.facing = nil
        }
        record("gps", [(.ok, "\(isOn)"), (.source, "map")])
    }

    private var worksAlways: Bool { authorization == .authorizedAlways && isNeeded }

    var isAllowed: Bool { authorization == .authorizedAlways || authorization == .authorizedWhenInUse }

    /// One position, while the app has only a few seconds in the background.
    private func probe() {
        guard probeHold == nil else { return }
        probeHold = BackgroundHold("probe")
        single.requestLocation()
    }

    /// iOS always answers a single request, with a position or with an error.
    private func endProbe() {
        probeHold?.end()
        probeHold = nil
    }

    /// iOS may hand over the last known place first. Taken as new, it would look like
    /// a departure seen in time, or become a false starting point.
    private func received(_ location: CLLocation, afterWake: Bool = false) {
        // An answer can still come after the phone was erased.
        guard isNeeded, location.horizontalAccuracy >= 0 else { return }
        let age = Date.now.timeIntervalSince(location.timestamp)
        guard age <= 30 || afterWake else {
            record("stale", [(.age, String(format: "%.0f", age))])
            return
        }
        let fix = Fix(
            lat: location.coordinate.latitude, lon: location.coordinate.longitude,
            accuracyM: location.horizontalAccuracy, at: location.timestamp
        )
        myFix = fix
        checkMyFix()
        handle(.fix(fix), "fix", [
            (.accuracy, String(format: "%.0f", location.horizontalAccuracy)), (.age, String(format: "%.0f", age)),
        ])
    }

    /// For the demonstration: a place that is not mine, and no sensor.
    func stand(at place: Place) {
        myFix = Fix(lat: place.lat, lon: place.lon, accuracyM: 10, at: .now)
    }

    /// Called also as time passes: without new positions nothing else would tell.
    func checkMyFix(hasJustStopped: Bool = false) {
        let isOld = myFix.map {
            isMyPlaceOld(age: -$0.at.timeIntervalSinceNow, wasOld: isMyFixOld, isMoving: state == .moving, hasJustStopped: hasJustStopped)
        } ?? false
        if isOld != isMyFixOld { isMyFixOld = isOld }
    }

    private func woke(_ cause: WakeCause) {
        let background = UIApplication.shared.applicationState == .background
        handle(.woke(cause), "wake", [(.cause, cause.rawValue), (.background, "\(background)")])
    }

    /// The session must exist again right after every launch, also in the background.
    /// Creating it without the permission would ask for it before any explanation.
    private func renewServiceSession() {
        if worksAlways {
            if service == nil { service = CLServiceSession(authorization: .always) }
        } else {
            service?.invalidate()
            service = nil
        }
    }

    /// The message from iOS can come late: on opening, and every minute, the permission is
    /// read again. A new manager, because an old one may still hold the old answer.
    func checkPermission() { permissionIs(CLLocationManager(), seenBy: "app") }

    private func permissionIs(_ manager: CLLocationManager, seenBy source: String) {
        isPrecise = manager.accuracyAuthorization == .fullAccuracy
        guard manager.authorizationStatus != authorization else { return }
        authorization = manager.authorizationStatus
        permissionChanged(source)
    }

    private func permissionChanged(_ source: String) {
        renewServiceSession()
        watchZone()
        followOnMap()
        handle(.permission(always: worksAlways), "state", [(.source, source)])
    }

    // MARK: Zone

    /// Listening opens a session of its own, and iOS would ask for the permission at once,
    /// before any explanation: so it waits for the answer.
    private func watchZone() {
        guard authorization != .notDetermined, !isWatchingZone else { return }
        isWatchingZone = true
        zoneWork = Task { [weak self] in
            let monitor = await CLMonitor("engine")
            self?.zoneMonitor = monitor
            Task { [weak self] in
                do {
                    for try await event in await monitor.events where event.state == .unsatisfied {
                        self?.woke(.zoneExit)
                    }
                } catch {
                    self?.record("error", [(.message, "ZoneEventsEnded")])
                }
            }
        }
    }

    /// Changes run one after the other, in the order they were asked for.
    private func setZone(_ wanted: Fix?) {
        guard !zoneIsOurs || wanted != zone else { return }
        zoneIsOurs = true
        zone = wanted
        let previous = zoneWork
        let radius = engine.thresholds.zoneRadiusM
        // Without the zone, a suspended app would miss the next departure.
        let hold = BackgroundHold("zone")
        zoneWork = Task { [weak self] in
            defer { hold.end() }
            await previous?.value
            guard let monitor = self?.zoneMonitor else { return }
            guard let wanted else { return await monitor.remove("zone") }
            let center = CLLocationCoordinate2D(latitude: wanted.lat, longitude: wanted.lon)
            let condition = CLMonitor.CircularGeographicCondition(center: center, radius: radius)
            await monitor.add(condition, identifier: "zone", assuming: .satisfied)
        }
    }

    // MARK: Diary

    func record(_ type: String, _ detail: [(DetailKey, String)] = []) {
        let device = UIDevice.current
        journal.record(
            type, state,
            // Below zero the level is unknown, as on the simulator.
            batteryPct: device.batteryLevel < 0 ? -1 : Int((device.batteryLevel * 100).rounded()),
            charging: device.batteryState != .unplugged,
            detail
        )
    }
}

/// On its own, because it changes many times a second: only what draws it is drawn again.
@MainActor @Observable
final class Compass {
    fileprivate(set) var facing: Facing?
}

@MainActor
func openSettings() {
    UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!)
}

/// Asks iOS for a little more time in the background, for one piece of work.
@MainActor
final class BackgroundHold {
    private var id = UIBackgroundTaskIdentifier.invalid

    init(_ name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in self?.end() }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}

extension LocationController: @MainActor CLLocationManagerDelegate {
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard manager === monitors else { return }
        permissionIs(manager, seenBy: "ios")
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        var afterWake = false
        if manager === monitors {
            if firstChangeIsOld { firstChangeIsOld = false } else { afterWake = true }
        }
        if afterWake { woke(.significantChange) }
        received(location, afterWake: afterWake)
        if manager === single { endProbe() }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateHeading heading: CLHeading) {
        // One can still arrive after the map was closed.
        guard isFollowingOnMap else { return }
        compass.facing = Facing(north: heading.trueHeading, accuracy: heading.headingAccuracy, after: compass.facing)
    }

    func locationManager(_ manager: CLLocationManager, didVisit visit: CLVisit) {
        // Visits report arrivals too, with an end in the distant future: those are not departures.
        if visit.departureDate == .distantFuture {
            record("visit")
        } else {
            woke(.visit)
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        record("error", [(.message, "CLError \((error as NSError).code)")])
        if manager === single { endProbe() }
    }
}
