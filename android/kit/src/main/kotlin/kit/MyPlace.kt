package kit

import engine.Fix
import kotlin.math.atan2

private const val PATIENCE_MS = 15_000L

/** No position arrives this late: the clock of the phone was moved back. */
private const val CLOCK_MOVED_MS = 60_000L

/** Whether my dot moves here. A good position is not left for a poor one, unless it is getting old. */
fun Fix.replacesOnMap(shown: Fix?): Boolean {
    if (shown == null) return true
    val passed = atMs - shown.atMs
    return passed < -CLOCK_MOVED_MS || passed >= 0 && (accuracyM <= shown.accuracyM * 1.5f || passed >= PATIENCE_MS)
}

/**
 * Whether my last position, [ageMs] old, may no longer be where I am. [wasOld] is the previous answer:
 * only a new position changes it back.
 *
 * Without a signal a trip is taken as over after some minutes. The phone then says that it is still, but
 * not where: a tunnel looks the same as a parked car.
 */
fun isMyPlaceOld(ageMs: Long, wasOld: Boolean, isMoving: Boolean, hasJustStopped: Boolean): Boolean =
    ageMs > 60_000 && (wasOld || hasJustStopped || isMoving && ageMs > 5 * 60_000)

/**
 * Degrees clockwise from the north. [rotation] is the matrix of Android, which turns the axes of the
 * phone into east, north and up.
 *
 * Between the top of the phone and its back there is always one that points ahead: the first when it
 * lies flat, the second when it is held upright.
 */
fun headingOf(rotation: FloatArray): Double {
    val east = (rotation[1] - rotation[2]).toDouble()
    val north = (rotation[4] - rotation[5]).toDouble()
    return (Math.toDegrees(atan2(east, north)) + 360) % 360
}
