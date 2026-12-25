package kit

import engine.Fix
import engine.Source
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class MyPlaceTest {
    private fun fix(accuracy: Float, atMs: Long) = Fix(0.0, 0.0, accuracy, Source.GPS, atMs)

    @Test
    fun theFirstPositionIsShown() = assertTrue(fix(500f, 0).replacesOnMap(null))

    /** The network and the satellites speak in turn: the dot must not jump between them. */
    @Test
    fun aMuchWorsePositionWaits() {
        val good = fix(5f, 0)
        assertFalse(fix(40f, 3_000).replacesOnMap(good))
        assertTrue(fix(7f, 3_000).replacesOnMap(good))
        assertTrue(fix(40f, 20_000).replacesOnMap(good))
    }

    @Test
    fun aBetterPositionIsShownAtOnce() = assertTrue(fix(5f, 1_000).replacesOnMap(fix(40f, 0)))

    @Test
    fun anOlderPositionIsNotShown() = assertFalse(fix(5f, 0).replacesOnMap(fix(40f, 1_000)))

    /** Otherwise the dot would stay where it was until the clock catches up. */
    @Test
    fun aClockMovedBackDoesNotStopTheDot() = assertTrue(fix(40f, 0).replacesOnMap(fix(5f, 3_600_000)))

    @Test
    fun onTheMoveAPositionGetsOldInFiveMinutes() {
        assertFalse(isMyPlaceOld(300_000, wasOld = false, isMoving = true, hasJustStopped = false))
        assertTrue(isMyPlaceOld(301_000, wasOld = false, isMoving = true, hasJustStopped = false))
    }

    /** At home the last position stays true for hours. */
    @Test
    fun whileStillItDoesNotGetOld() =
        assertFalse(isMyPlaceOld(36_000_000, wasOld = false, isMoving = false, hasJustStopped = false))

    /** In a tunnel the trip ends for lack of signal: the place is still the one before the tunnel. */
    @Test
    fun stoppingWithoutASignalDoesNotMakeItTrueAgain() {
        assertTrue(isMyPlaceOld(301_000, wasOld = true, isMoving = false, hasJustStopped = true))
        assertTrue(isMyPlaceOld(290_000, wasOld = false, isMoving = false, hasJustStopped = true))
        assertTrue(isMyPlaceOld(900_000, wasOld = true, isMoving = false, hasJustStopped = false))
    }

    @Test
    fun aNewPositionIsNeverOld() {
        assertFalse(isMyPlaceOld(0, wasOld = true, isMoving = true, hasJustStopped = false))
        assertFalse(isMyPlaceOld(5_000, wasOld = false, isMoving = false, hasJustStopped = true))
        // The clock of the phone was moved back.
        assertFalse(isMyPlaceOld(-3_600_000, wasOld = true, isMoving = true, hasJustStopped = false))
    }

    /** Rows are east, north and up; columns are the right side, the top and the screen of the phone. */
    @Test
    fun aPhoneLyingFlatPointsWithItsTop() {
        val north = floatArrayOf(1f, 0f, 0f, 0f, 1f, 0f, 0f, 0f, 1f)
        val east = floatArrayOf(0f, 1f, 0f, -1f, 0f, 0f, 0f, 0f, 1f)
        assertEquals(0.0, headingOf(north), 0.001)
        assertEquals(90.0, headingOf(east), 0.001)
    }

    /** Held up in front of the eyes its top points to the sky, and its back to where one looks. */
    @Test
    fun aPhoneHeldUprightPointsWithItsBack() {
        val north = floatArrayOf(1f, 0f, 0f, 0f, 0f, -1f, 0f, 1f, 0f)
        val west = floatArrayOf(0f, 0f, 1f, 1f, 0f, 0f, 0f, 1f, 0f)
        assertEquals(0.0, headingOf(north), 0.001)
        assertEquals(270.0, headingOf(west), 0.001)
    }
}
