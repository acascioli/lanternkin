import Foundation
import Testing
@testable import EngineCore

private let minute: TimeInterval = 60

/// A point `meters` east of the origin, on the equator.
private func at(_ meters: Double, accuracy: Double = 20) -> Fix {
    Fix(lat: 0, lon: meters / 111_195, accuracyM: accuracy, at: Date(timeIntervalSince1970: 0))
}

@Suite struct EngineTests {
    var engine = Engine()

    /// Still at the origin, with the start send already made at time 0.
    mutating func settle() {
        _ = engine.apply(.woke(.launch), at: 0)
        _ = engine.apply(.fix(at(0)), at: 0)
    }

    /// Moving since time 0, with the departure send made at time 0.
    mutating func depart() {
        settle()
        _ = engine.apply(.woke(.significantChange), at: 0)
        _ = engine.apply(.fix(at(0)), at: 0)
    }

    @Test func distanceMatchesTheEquatorScale() {
        #expect(abs(distanceM(at(0), at(1_000)) - 1_000) < 1)
        #expect(distanceM(at(5), at(5)) == 0)
    }

    @Test mutating func launchDoesNotStartMoving() {
        let outcome = engine.apply(.woke(.launch), at: 0)
        #expect(outcome.state == .still)
        #expect(outcome.probeNow)
        #expect(outcome.send == nil)
        #expect(outcome.plan == SensingPlan(continuous: false, monitors: true, zone: nil))
    }

    @Test mutating func launchWhileMovingKeepsMoving() {
        depart()
        #expect(engine.apply(.woke(.launch), at: 10).state == .moving)
    }

    @Test mutating func firstFixSetsAnchorAndSends() {
        _ = engine.apply(.woke(.launch), at: 0)
        let outcome = engine.apply(.fix(at(0)), at: 0)
        #expect(outcome.state == .still)
        #expect(outcome.send == .start)
        #expect(outcome.plan.zone == at(0))
    }

    @Test(arguments: [WakeCause.significantChange, .visit, .zoneExit])
    func wakeMovesImmediately(cause: WakeCause) {
        var engine = Engine()
        _ = engine.apply(.woke(.launch), at: 0)
        _ = engine.apply(.fix(at(0)), at: 0)
        let outcome = engine.apply(.woke(cause), at: 1)
        #expect(outcome.state == .moving)
        #expect(outcome.probeNow)
        #expect(outcome.send == nil)
        #expect(outcome.plan == SensingPlan(continuous: true, monitors: true, zone: nil))
    }

    @Test mutating func firstFixAfterWakeSendsDeparture() {
        settle()
        _ = engine.apply(.woke(.zoneExit), at: 1)
        let outcome = engine.apply(.fix(at(0)), at: 2)
        #expect(outcome.state == .moving)
        #expect(outcome.send == .departure)
    }

    @Test mutating func fixFarAwayStartsMoving() {
        settle()
        let outcome = engine.apply(.fix(at(222)), at: 5 * minute)
        #expect(outcome.state == .moving)
        #expect(outcome.send == .departure)
    }

    @Test mutating func poorFixIsNotADeparture() {
        settle()
        let outcome = engine.apply(.fix(at(150, accuracy: 200)), at: 5 * minute)
        #expect(outcome.state == .still)
        #expect(outcome.send == nil)
    }

    @Test mutating func movingSendsEveryTwoMinutes() {
        depart()
        #expect(engine.apply(.fix(at(10)), at: 119).send == nil)
        #expect(engine.apply(.fix(at(10)), at: 120).send == .moving)
    }

    @Test mutating func movingSendsAfter250m() {
        depart()
        #expect(engine.apply(.fix(at(222)), at: 40).send == nil)
        #expect(engine.apply(.fix(at(278)), at: 50).send == .moving)
    }

    @Test mutating func displacementKeepsItMoving() {
        depart()
        _ = engine.apply(.fix(at(400)), at: 4 * minute)
        #expect(engine.apply(.fix(at(400)), at: 8 * minute).state == .moving)
    }

    @Test mutating func stillAfterFiveMinutes() {
        depart()
        #expect(engine.apply(.fix(at(10)), at: 5 * minute - 1).state == .moving)
        let outcome = engine.apply(.fix(at(10)), at: 5 * minute)
        #expect(outcome.state == .still)
        #expect(outcome.send == .arrival)
    }

    @Test mutating func zoneIsCenteredOnArrival() {
        depart()
        _ = engine.apply(.fix(at(1_000)), at: minute)
        let outcome = engine.apply(.fix(at(1_010)), at: 6 * minute)
        #expect(outcome.send == .arrival)
        #expect(outcome.plan == SensingPlan(continuous: false, monitors: true, zone: at(1_010)))
    }

    @Test mutating func noFixesWhileMovingReturnsStill() {
        settle()
        _ = engine.apply(.woke(.visit), at: 0)
        #expect(engine.apply(.tick, at: 4 * minute).state == .moving)
        let outcome = engine.apply(.tick, at: 5 * minute)
        #expect(outcome.state == .still)
        #expect(outcome.send == nil)
        #expect(!outcome.plan.continuous)
    }

    /// The system stops delivering positions once the phone is stationary.
    @Test mutating func tickClosesTheMovementWithTheLastFix() {
        depart()
        _ = engine.apply(.fix(at(1_000)), at: minute)
        _ = engine.apply(.fix(at(1_020)), at: 2 * minute)
        let outcome = engine.apply(.tick, at: 6 * minute)
        #expect(outcome.state == .still)
        #expect(outcome.send == .arrival)
        #expect(outcome.plan.zone == at(1_020))
    }

    /// iOS says so just before it suspends the app: later there is no tick.
    @Test mutating func stationaryClosesTheMovementAtOnce() {
        depart()
        _ = engine.apply(.fix(at(1_000)), at: minute)
        let outcome = engine.apply(.stationary, at: 2 * minute)
        #expect(outcome.state == .still)
        #expect(outcome.send == .arrival)
        #expect(outcome.plan == SensingPlan(continuous: false, monitors: true, zone: at(1_000)))
    }

    @Test mutating func stationaryWithoutPositionsAsksForOne() {
        settle()
        _ = engine.apply(.woke(.zoneExit), at: 1)
        let outcome = engine.apply(.stationary, at: 2)
        #expect(outcome.state == .moving)
        #expect(outcome.send == nil)
        #expect(outcome.probeNow)
    }

    /// Suspended while moving, resumed hours later because the phone moves again.
    @Test mutating func fixAfterALongSuspensionIsADeparture() {
        depart()
        _ = engine.apply(.fix(at(1_000)), at: minute)
        let outcome = engine.apply(.fix(at(1_005)), at: 180 * minute)
        #expect(outcome.state == .moving)
        #expect(outcome.send == .departure)
        #expect(engine.apply(.fix(at(1_005)), at: 180 * minute + 1).state == .moving)
    }

    @Test mutating func tickAfterALongSuspensionStartsAgain() {
        depart()
        _ = engine.apply(.fix(at(1_000)), at: minute)
        let tick = engine.apply(.tick, at: 180 * minute)
        #expect(tick.state == .moving)
        #expect(tick.send == nil)
        #expect(tick.probeNow)
        #expect(engine.apply(.fix(at(1_005)), at: 180 * minute + 1).send == .departure)
    }

    @Test mutating func wakeAfterALongSuspensionStartsAgain() {
        depart()
        let wake = engine.apply(.woke(.significantChange), at: 180 * minute)
        #expect(wake.state == .moving)
        #expect(wake.probeNow)
        #expect(engine.apply(.fix(at(600)), at: 180 * minute + 1).send == .departure)
    }

    @Test mutating func wakeCanHappenAgainAfterStill() {
        depart()
        _ = engine.apply(.fix(at(10)), at: 5 * minute)
        let outcome = engine.apply(.woke(.significantChange), at: 6 * minute)
        #expect(outcome.state == .moving)
        #expect(outcome.probeNow)
    }

    @Test mutating func tickWhileStillDoesNothing() {
        settle()
        let outcome = engine.apply(.tick, at: 60 * minute)
        #expect(outcome.state == .still)
        #expect(outcome.send == nil)
        #expect(!outcome.probeNow)
    }

    @Test mutating func pausedKeepsMonitors() {
        depart()
        let expected = Outcome(
            state: .paused,
            plan: SensingPlan(continuous: false, monitors: true, zone: nil),
            send: nil,
            probeNow: false
        )
        let events: [EngineEvent] = [
            .pauseStarted, .woke(.launch), .woke(.significantChange), .woke(.visit), .woke(.zoneExit),
            .fix(at(5_000)), .stationary, .tick, .permission(always: true), .pauseStarted,
        ]
        for (index, event) in events.enumerated() {
            #expect(engine.apply(event, at: Double(index) * 10 * minute) == expected, "\(event)")
        }
    }

    @Test mutating func resumeStartsClean() {
        settle()
        _ = engine.apply(.pauseStarted, at: 1)
        _ = engine.apply(.fix(at(4_000)), at: 2)
        let resumed = engine.apply(.pauseEnded, at: 60 * minute)
        #expect(resumed.state == .still)
        #expect(resumed.probeNow)
        #expect(resumed.plan.zone == nil)
        #expect(engine.apply(.fix(at(5_000)), at: 60 * minute + 1).send == .start)
    }

    @Test mutating func revokedPermissionBlocks() {
        depart()
        let outcome = engine.apply(.permission(always: false), at: 1)
        #expect(outcome == Outcome(
            state: .blocked,
            plan: SensingPlan(continuous: false, monitors: false, zone: nil),
            send: nil,
            probeNow: false
        ))
        #expect(engine.apply(.fix(at(5_000)), at: 2).send == nil)
    }

    @Test mutating func grantedPermissionStartsClean() {
        _ = engine.apply(.permission(always: false), at: 0)
        let outcome = engine.apply(.permission(always: true), at: 1)
        #expect(outcome.state == .still)
        #expect(outcome.probeNow)
        #expect(outcome.plan.monitors)
    }

    @Test mutating func pauseSurvivesARevokedPermission() {
        settle()
        _ = engine.apply(.pauseStarted, at: 1)
        _ = engine.apply(.permission(always: false), at: 2)
        #expect(engine.apply(.pauseEnded, at: 3).state == .blocked)
        _ = engine.apply(.pauseStarted, at: 4)
        #expect(engine.apply(.permission(always: true), at: 5).state == .paused)
    }

    // MARK: What leaves the phone

    @Test mutating func sendCarriesItsPosition() {
        depart()
        _ = engine.apply(.fix(at(1_000)), at: minute)
        #expect(engine.apply(.fix(at(1_050)), at: minute + 1).fix == nil)
        let arrival = engine.apply(.tick, at: 6 * minute)
        #expect(arrival.send == .arrival)
        #expect(arrival.fix == at(1_050))
    }

    /// On a motorway 250 m pass in seven seconds.
    @Test mutating func fastMovementSendsAtMostEveryThirtySeconds() {
        depart()
        #expect(engine.apply(.fix(at(1_000)), at: 29).send == nil)
        #expect(engine.apply(.fix(at(1_040)), at: 30).send == .moving)
    }

    // MARK: Heartbeat

    @Test mutating func heartbeatWhileStillAsksForAPositionAndSendsIt() {
        settle()
        let asked = engine.apply(.heartbeat, at: 60 * minute)
        #expect(asked.state == .still)
        #expect(asked.probeNow)
        #expect(asked.send == nil)
        #expect(engine.apply(.fix(at(5)), at: 60 * minute + 1).send == .heartbeat)
        #expect(engine.apply(.fix(at(5)), at: 60 * minute + 2).send == nil)
    }

    @Test mutating func heartbeatFarAwayIsADeparture() {
        settle()
        _ = engine.apply(.heartbeat, at: 60 * minute)
        #expect(engine.apply(.fix(at(3_000)), at: 60 * minute + 1).send == .departure)
    }

    @Test mutating func heartbeatWhileMovingChangesNothing() {
        depart()
        let outcome = engine.apply(.heartbeat, at: 10)
        #expect(outcome.state == .moving)
        #expect(!outcome.probeNow)
        #expect(engine.apply(.fix(at(10)), at: 11).send == nil)
    }

    @Test mutating func heartbeatWhilePausedSendsNothing() {
        settle()
        _ = engine.apply(.pauseStarted, at: 1)
        #expect(!engine.apply(.heartbeat, at: 2).probeNow)
        #expect(engine.apply(.fix(at(5)), at: 3).send == nil)
        _ = engine.apply(.pauseEnded, at: 4)
        #expect(engine.apply(.fix(at(5)), at: 5).send == .start)
    }

    // MARK: Low Power Mode

    @Test mutating func lowPowerSendsEveryFiveMinutes() {
        depart()
        _ = engine.apply(.lowPower(true), at: 0)
        #expect(engine.apply(.fix(at(2_000)), at: 2 * minute).send == nil)
        #expect(engine.apply(.fix(at(4_000)), at: 5 * minute - 1).send == nil)
        #expect(engine.apply(.fix(at(4_500)), at: 5 * minute).send == .moving)
        _ = engine.apply(.lowPower(false), at: 5 * minute)
        #expect(engine.apply(.fix(at(4_510)), at: 7 * minute).send == .moving)
    }

    // MARK: Poor positions

    @Test mutating func poorFixWhileMovingIsNotSent() {
        depart()
        #expect(engine.apply(.fix(at(50, accuracy: 201)), at: 2 * minute).send == nil)
        #expect(engine.apply(.fix(at(50, accuracy: 200)), at: 2 * minute + 1).send == .moving)
    }

    /// In open country every position may be poor: far enough, it still says more than the old one.
    @Test mutating func poorFixInAnotherPlaceIsSent() {
        depart()
        #expect(engine.apply(.fix(at(5_000, accuracy: 1_000)), at: 2 * minute).send == .moving)
    }

    @Test mutating func poorFixIsSentWhenItIsTheOnlyOneAfterADeparture() {
        settle()
        _ = engine.apply(.woke(.zoneExit), at: 1)
        #expect(engine.apply(.fix(at(100, accuracy: 900)), at: 2).send == .departure)
        #expect(engine.apply(.fix(at(300)), at: 5).send == .moving)
        #expect(engine.apply(.fix(at(320)), at: 6).send == nil)
    }

    /// With the approximate location the others see a circle of 2 km: they must not look at it until the next signal.
    @Test mutating func aGoodPositionReplacesAPoorOneWhileStill() {
        _ = engine.apply(.woke(.launch), at: 0)
        #expect(engine.apply(.fix(at(0, accuracy: 2_000)), at: 0).send == .start)
        let better = engine.apply(.fix(at(300)), at: 60)
        #expect(better.send == .start)
        #expect(better.state == .still)
        #expect(better.fix == at(300))
        #expect(better.plan.zone == at(300))
        #expect(engine.apply(.fix(at(300)), at: 61).send == nil)
    }

    /// Measured from the poor one, nothing under 2 km would look like a departure.
    @Test mutating func aGoodPositionTakesThePlaceOfAPoorAnchor() {
        _ = engine.apply(.woke(.launch), at: 0)
        _ = engine.apply(.fix(at(0, accuracy: 2_000)), at: 0)
        _ = engine.apply(.fix(at(300)), at: 60)
        #expect(engine.apply(.fix(at(900)), at: 120).send == .departure)
    }

    /// One send is enough: the signal that was asked for has just left.
    @Test mutating func theBetterPositionAnswersThePeriodicSignal() {
        _ = engine.apply(.woke(.launch), at: 0)
        _ = engine.apply(.fix(at(0, accuracy: 2_000)), at: 0)
        _ = engine.apply(.heartbeat, at: 60)
        #expect(engine.apply(.fix(at(300)), at: 61).send == .start)
        #expect(engine.apply(.fix(at(300)), at: 62).send == nil)
    }

    /// The first position after a signal is often a rough one: the good one that follows must not be lost.
    @Test mutating func aGoodPositionFollowsAPoorSignal() {
        settle()
        _ = engine.apply(.heartbeat, at: 60)
        #expect(engine.apply(.fix(at(0, accuracy: 1_500)), at: 61).send == .heartbeat)
        let better = engine.apply(.fix(at(5)), at: 62)
        #expect(better.send == .heartbeat)
        #expect(better.fix == at(5))
        #expect(better.state == .still)
        #expect(engine.apply(.fix(at(5)), at: 63).send == nil)
    }

    @Test mutating func arrivalUsesTheLastGoodPosition() {
        depart()
        _ = engine.apply(.fix(at(1_000)), at: minute)
        _ = engine.apply(.fix(at(1_300, accuracy: 800)), at: 2 * minute)
        let arrival = engine.apply(.fix(at(1_300, accuracy: 800)), at: 6 * minute)
        #expect(arrival.send == .arrival)
        #expect(arrival.fix == at(1_000))
        #expect(arrival.plan.zone == at(1_000))
    }
}
