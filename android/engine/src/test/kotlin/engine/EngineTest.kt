package engine

import engine.EngineState.BLOCKED
import engine.EngineState.MOVING
import engine.EngineState.PAUSED
import engine.EngineState.STILL
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

private const val SECOND = 1_000L
private const val MINUTE = 60 * SECOND

class EngineTest {
    private val engine = Engine()

    /** A point [meters] east of the origin, on the equator. */
    private fun at(meters: Double, accuracy: Float = 20f, source: Source = Source.NETWORK) =
        Fix(lat = 0.0, lon = meters / 111_195.0, accuracyM = accuracy, source = source, atMs = 0)

    private fun fix(nowMs: Long, meters: Double, accuracy: Float = 20f, source: Source = Source.NETWORK) =
        engine.apply(FixReceived(nowMs, at(meters, accuracy, source)))

    /** Still at the origin, with the START send already made at time 0. */
    private fun settle() {
        engine.apply(Started(0))
        fix(0, 0.0)
    }

    /** Moving since time 0, with the DEPARTURE send made at time 0. */
    private fun depart() {
        settle()
        engine.apply(MotionSensed(0))
        fix(0, 0.0)
    }

    @Test
    fun distanceMatchesTheEquatorScale() {
        assertEquals(1_000.0, distanceM(at(0.0), at(1_000.0)), 1.0)
        assertEquals(0.0, distanceM(at(5.0), at(5.0)))
    }

    @Test
    fun startAsksForAFix() {
        val outcome = engine.apply(Started(0))
        assertEquals(STILL, outcome.state)
        assertTrue(outcome.probeNow)
        assertNull(outcome.send)
        assertTrue(outcome.plan.motionSensor)
        assertEquals(5 * MINUTE, outcome.plan.networkEveryMs)
        assertEquals(15 * MINUTE, outcome.plan.checkAtMs)
        assertNull(outcome.plan.gpsEveryMs)
    }

    @Test
    fun firstFixSetsAnchorAndSends() {
        engine.apply(Started(0))
        val outcome = fix(0, 0.0)
        assertEquals(STILL, outcome.state)
        assertEquals(SendReason.START, outcome.send)
    }

    @Test
    fun motionSensorMovesImmediately() {
        settle()
        val outcome = engine.apply(MotionSensed(SECOND))
        assertEquals(MOVING, outcome.state)
        assertTrue(outcome.probeNow)
        assertNull(outcome.send)
        assertEquals(30 * SECOND, outcome.plan.networkEveryMs)
    }

    @Test
    fun firstFixAfterMotionSendsDeparture() {
        settle()
        engine.apply(MotionSensed(SECOND))
        val outcome = fix(2 * SECOND, 0.0)
        assertEquals(MOVING, outcome.state)
        assertEquals(SendReason.DEPARTURE, outcome.send)
    }

    @Test
    fun networkFixFarAwayStartsMoving() {
        settle()
        val outcome = fix(5 * MINUTE, 222.0)
        assertEquals(MOVING, outcome.state)
        assertEquals(SendReason.DEPARTURE, outcome.send)
    }

    @Test
    fun poorFixIsNotADeparture() {
        settle()
        val outcome = fix(5 * MINUTE, 150.0, accuracy = 200f)
        assertEquals(STILL, outcome.state)
        assertNull(outcome.send)
    }

    @Test
    fun movingSendsEveryTwoMinutes() {
        depart()
        assertNull(fix(119 * SECOND, 10.0).send)
        assertEquals(SendReason.MOVING, fix(120 * SECOND, 10.0).send)
    }

    @Test
    fun movingSendsAfter250m() {
        depart()
        assertNull(fix(40 * SECOND, 249.0).send)
        assertEquals(SendReason.MOVING, fix(41 * SECOND, 251.0).send)
    }

    @Test
    fun displacementKeepsItMoving() {
        depart()
        fix(4 * MINUTE, 400.0)
        assertEquals(MOVING, fix(8 * MINUTE, 400.0).state)
    }

    @Test
    fun stillAfterFiveMinutes() {
        depart()
        assertEquals(MOVING, fix(5 * MINUTE - 1, 10.0).state)
        val outcome = fix(5 * MINUTE, 10.0)
        assertEquals(STILL, outcome.state)
        assertEquals(SendReason.ARRIVAL, outcome.send)
        assertTrue(outcome.plan.motionSensor)
        assertNull(outcome.plan.gpsEveryMs)
    }

    @Test
    fun arrivalMovesTheAnchor() {
        depart()
        fix(MINUTE, 1_000.0)
        fix(6 * MINUTE, 1_000.0)
        assertEquals(STILL, fix(11 * MINUTE, 1_010.0).state)
    }

    @Test
    fun noFixesWhileMovingReturnsStill() {
        settle()
        // Each check comes when the engine asks for it, like the alarm does.
        val first = engine.apply(MotionSensed(0)).plan.checkAtMs!!
        val second = engine.apply(CheckDue(first))
        assertEquals(MOVING, second.state)
        assertEquals(60 * SECOND, second.plan.gpsEveryMs)
        val outcome = engine.apply(CheckDue(second.plan.checkAtMs!!))
        assertEquals(STILL, outcome.state)
        assertNull(outcome.send)
        assertNull(outcome.plan.gpsEveryMs)
    }

    @Test
    fun motionCanFireAgainAfterStill() {
        depart()
        fix(5 * MINUTE, 10.0)
        val outcome = engine.apply(MotionSensed(6 * MINUTE))
        assertEquals(MOVING, outcome.state)
        assertTrue(outcome.probeNow)
    }

    @Test
    fun checkWhileStillProbes() {
        settle()
        val outcome = engine.apply(CheckDue(15 * MINUTE))
        assertEquals(STILL, outcome.state)
        assertTrue(outcome.probeNow)
        assertNull(outcome.send)
    }

    @Test
    fun hourlySignalWhenStill() {
        settle()
        assertNull(fix(59 * MINUTE, 0.0).send)
        assertEquals(SendReason.HOURLY, fix(60 * MINUTE, 0.0).send)
        assertNull(fix(61 * MINUTE, 0.0).send)
    }

    @Test
    fun gpsOnlyWhenNetworkMissingOrPoor() {
        depart()
        assertNull(fix(30 * SECOND, 100.0, accuracy = 40f).plan.gpsEveryMs)
        assertEquals(60 * SECOND, fix(60 * SECOND, 200.0, accuracy = 150f).plan.gpsEveryMs)
        assertNull(fix(90 * SECOND, 300.0, accuracy = 40f).plan.gpsEveryMs)
        val missing = engine.apply(CheckDue(90 * SECOND + 90 * SECOND + 1))
        assertEquals(60 * SECOND, missing.plan.gpsEveryMs)
    }

    @Test
    fun gpsStartsAtOnceWhenNetworkWasNeverSeen() {
        engine.apply(Started(0))
        fix(0, 0.0, source = Source.GPS)
        assertEquals(60 * SECOND, engine.apply(MotionSensed(SECOND)).plan.gpsEveryMs)
    }

    @Test
    fun gpsWaitsForNetworkAtDeparture() {
        settle()
        assertNull(engine.apply(MotionSensed(10 * MINUTE)).plan.gpsEveryMs)
        assertEquals(60 * SECOND, engine.apply(CheckDue(10 * MINUTE + 90 * SECOND + 1)).plan.gpsEveryMs)
    }

    @Test
    fun checkComesAsSoonAsTheNetworkIsMissing() {
        depart()
        assertEquals(20 * SECOND + 90 * SECOND + 1, fix(20 * SECOND, 100.0).plan.checkAtMs)
        val missing = engine.apply(CheckDue(110 * SECOND + 1))
        assertEquals(60 * SECOND, missing.plan.gpsEveryMs)
        assertEquals(110 * SECOND + 1 + 5 * MINUTE, missing.plan.checkAtMs)
    }

    @Test
    fun fixesWhileStillDoNotPostponeTheCheck() {
        settle()
        assertEquals(15 * MINUTE, fix(5 * MINUTE, 0.0).plan.checkAtMs)
        assertEquals(30 * MINUTE, engine.apply(CheckDue(15 * MINUTE)).plan.checkAtMs)
    }

    @Test
    fun lateCheckTriesGpsBeforeGivingUp() {
        depart()
        fix(MINUTE, 1_000.0)
        val late = engine.apply(CheckDue(10 * MINUTE))
        assertEquals(MOVING, late.state)
        assertEquals(60 * SECOND, late.plan.gpsEveryMs)
        assertEquals(STILL, engine.apply(CheckDue(15 * MINUTE)).state)
    }

    @Test
    fun checkClosesTheMovementWithTheLastFix() {
        depart()
        fix(MINUTE, 1_000.0)
        for (second in 90L..330L step 30) fix(second * SECOND, 1_020.0)
        val outcome = engine.apply(CheckDue(6 * MINUTE))
        assertEquals(STILL, outcome.state)
        assertEquals(SendReason.ARRIVAL, outcome.send)
        assertNull(fix(7 * MINUTE, 1_020.0).send)
    }

    @Test
    fun pausedIgnoresEverything() {
        settle()
        val nothing = SensingPlan(null, null, motionSensor = false, checkAtMs = null)
        val events = listOf(
            PauseStarted(SECOND), Started(SECOND), MotionSensed(2 * SECOND),
            FixReceived(3 * SECOND, at(5_000.0)), CheckDue(2 * 60 * MINUTE), PermissionChanged(4 * SECOND, true),
        )
        for (event in events) {
            assertEquals(Outcome(PAUSED, nothing, send = null, fix = null, probeNow = false), engine.apply(event), "$event")
        }
    }

    @Test
    fun resumeStartsClean() {
        settle()
        engine.apply(PauseStarted(SECOND))
        val resumed = engine.apply(PauseEnded(60 * MINUTE))
        assertEquals(STILL, resumed.state)
        assertTrue(resumed.probeNow)
        assertEquals(SendReason.START, fix(60 * MINUTE + SECOND, 5_000.0).send)
    }

    @Test
    fun revokedPermissionBlocks() {
        depart()
        val outcome = engine.apply(PermissionChanged(SECOND, granted = false))
        assertEquals(BLOCKED, outcome.state)
        assertNull(outcome.send)
        assertFalse(outcome.probeNow)
        assertNull(outcome.plan.networkEveryMs)
        assertFalse(outcome.plan.motionSensor)
        assertNull(fix(2 * SECOND, 5_000.0).send)
    }

    @Test
    fun grantedPermissionStartsClean() {
        engine.apply(PermissionChanged(0, granted = false))
        val outcome = engine.apply(PermissionChanged(SECOND, granted = true))
        assertEquals(STILL, outcome.state)
        assertTrue(outcome.probeNow)
        assertNotNull(outcome.plan.networkEveryMs)
    }

    @Test
    fun pauseSurvivesARevokedPermission() {
        settle()
        engine.apply(PauseStarted(SECOND))
        engine.apply(PermissionChanged(2 * SECOND, granted = false))
        assertEquals(BLOCKED, engine.apply(PauseEnded(3 * SECOND)).state)
        engine.apply(PauseStarted(4 * SECOND))
        assertEquals(PAUSED, engine.apply(PermissionChanged(5 * SECOND, granted = true)).state)
    }

    @Test
    fun sendCarriesItsPosition() {
        engine.apply(Started(0))
        val start = fix(0, 0.0)
        assertEquals(at(0.0), start.fix)
        assertNull(fix(SECOND, 0.0).fix)
    }

    /** On a motorway 250 m pass in seven seconds. */
    @Test
    fun fastMovementSendsAtMostEveryThirtySeconds() {
        depart()
        assertNull(fix(29 * SECOND, 1_000.0).send)
        assertEquals(SendReason.MOVING, fix(30 * SECOND, 1_040.0).send)
    }

    @Test
    fun lowPowerSendsEveryFiveMinutes() {
        depart()
        engine.apply(LowPowerChanged(0, on = true))
        assertNull(fix(2 * MINUTE, 2_000.0).send)
        assertNull(fix(5 * MINUTE - 1, 4_000.0).send)
        assertEquals(SendReason.MOVING, fix(5 * MINUTE, 4_500.0).send)
        engine.apply(LowPowerChanged(5 * MINUTE, on = false))
        assertEquals(SendReason.MOVING, fix(7 * MINUTE, 4_510.0).send)
    }

    @Test
    fun poorFixWhileMovingIsNotSent() {
        depart()
        assertNull(fix(2 * MINUTE, 50.0, accuracy = 201f).send)
        assertEquals(SendReason.MOVING, fix(2 * MINUTE + 1, 50.0, accuracy = 200f).send)
    }

    /** In open country every position may be poor: far enough, it still says more than the old one. */
    @Test
    fun poorFixInAnotherPlaceIsSent() {
        depart()
        assertEquals(SendReason.MOVING, fix(2 * MINUTE, 5_000.0, accuracy = 1_000f).send)
    }

    @Test
    fun poorFixIsSentWhenItIsTheOnlyOneAfterADeparture() {
        settle()
        engine.apply(MotionSensed(SECOND))
        assertEquals(SendReason.DEPARTURE, fix(2 * SECOND, 100.0, accuracy = 900f).send)
        assertEquals(SendReason.MOVING, fix(5 * SECOND, 300.0).send)
        assertNull(fix(6 * SECOND, 320.0).send)
    }

    @Test
    fun arrivalUsesTheLastGoodPosition() {
        depart()
        fix(MINUTE, 1_000.0)
        fix(2 * MINUTE, 1_300.0, accuracy = 800f)
        val arrival = fix(6 * MINUTE, 1_300.0, accuracy = 800f)
        assertEquals(SendReason.ARRIVAL, arrival.send)
        assertEquals(at(1_000.0), arrival.fix)
    }

    /** Precise location was off, or the phone had just been switched on: the others are looking at a circle of 2 km. */
    @Test
    fun aGoodPositionReplacesAPoorOneWhileStill() {
        engine.apply(Started(0))
        assertEquals(SendReason.START, fix(0, 0.0, accuracy = 2_000f).send)
        assertNull(fix(30 * SECOND, 0.0, accuracy = 1_500f).send)
        val good = fix(MINUTE, 900.0)
        assertEquals(SendReason.START, good.send)
        assertEquals(STILL, good.state)
        assertNull(fix(2 * MINUTE, 905.0).send)
    }

    /** Measured from the poor one, nothing under 2 km would look like a departure. */
    @Test
    fun aGoodPositionTakesThePlaceOfAPoorAnchor() {
        engine.apply(Started(0))
        fix(0, 0.0, accuracy = 2_000f)
        fix(MINUTE, 900.0)
        val outcome = fix(2 * MINUTE, 1_100.0)
        assertEquals(MOVING, outcome.state)
        assertEquals(SendReason.DEPARTURE, outcome.send)
    }

    /** The network answers first and roughly, then the GPS: the good position must not be lost. */
    @Test
    fun aGoodPositionFollowsAPoorSignal() {
        settle()
        engine.apply(PositionWanted(MINUTE))
        assertEquals(SendReason.HOURLY, fix(MINUTE + SECOND, 0.0, accuracy = 1_500f).send)
        val better = fix(MINUTE + 2 * SECOND, 5.0)
        assertEquals(SendReason.HOURLY, better.send)
        assertEquals(at(5.0), better.fix)
        assertEquals(STILL, better.state)
        assertNull(fix(MINUTE + 3 * SECOND, 5.0).send)
    }

    /** Somebody opened the app, or asked: the others get a position even if the phone has not moved. */
    @Test
    fun aWantedPositionIsSentWhileStill() {
        settle()
        val asked = engine.apply(PositionWanted(MINUTE))
        assertTrue(asked.probeNow)
        assertNull(asked.send)
        assertEquals(SendReason.HOURLY, fix(MINUTE + SECOND, 5.0).send)
        assertNull(fix(2 * MINUTE, 5.0).send)
    }

    @Test
    fun aWantedPositionFarAwayIsADeparture() {
        settle()
        engine.apply(PositionWanted(MINUTE))
        assertEquals(SendReason.DEPARTURE, fix(MINUTE + SECOND, 1_000.0).send)
    }

    @Test
    fun aWantedPositionChangesNothingWhileMoving() {
        depart()
        assertFalse(engine.apply(PositionWanted(10 * SECOND)).probeNow)
        assertNull(fix(11 * SECOND, 10.0).send)
    }

    @Test
    fun aWantedPositionIsForgottenByAPause() {
        settle()
        engine.apply(PositionWanted(MINUTE))
        engine.apply(PauseStarted(MINUTE + SECOND))
        assertFalse(engine.apply(PositionWanted(2 * MINUTE)).probeNow)
        engine.apply(PauseEnded(3 * MINUTE))
        assertEquals(SendReason.START, fix(3 * MINUTE, 0.0).send)
        assertNull(fix(3 * MINUTE + SECOND, 0.0).send)
    }
}
