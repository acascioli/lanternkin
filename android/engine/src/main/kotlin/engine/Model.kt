package engine

enum class EngineState { STILL, MOVING, PAUSED, BLOCKED }

enum class Source { NETWORK, GPS }

enum class SendReason { START, DEPARTURE, MOVING, ARRIVAL, HOURLY }

/** [atMs] is when the phone was there, by its own clock. */
data class Fix(val lat: Double, val lon: Double, val accuracyM: Float, val source: Source, val atMs: Long)

/** Times are milliseconds since boot, so a clock change cannot affect the engine. */
sealed interface EngineEvent {
    val nowMs: Long
}

data class Started(override val nowMs: Long) : EngineEvent
data class MotionSensed(override val nowMs: Long) : EngineEvent
data class FixReceived(override val nowMs: Long, val fix: Fix) : EngineEvent
data class CheckDue(override val nowMs: Long) : EngineEvent

/** Somebody is looking, or has asked: one position now. */
data class PositionWanted(override val nowMs: Long) : EngineEvent
data class PauseStarted(override val nowMs: Long) : EngineEvent
data class PauseEnded(override val nowMs: Long) : EngineEvent
data class PermissionChanged(override val nowMs: Long, val granted: Boolean) : EngineEvent
data class LowPowerChanged(override val nowMs: Long, val on: Boolean) : EngineEvent

/** What the shell must keep switched on; null means off. [checkAtMs] is when the next [CheckDue] is due. */
data class SensingPlan(
    val networkEveryMs: Long?,
    val gpsEveryMs: Long?,
    val motionSensor: Boolean,
    val checkAtMs: Long?,
) {
    companion object {
        val OFF = SensingPlan(null, null, motionSensor = false, checkAtMs = null)
    }
}

data class Outcome(
    val state: EngineState,
    val plan: SensingPlan,
    val send: SendReason?,
    /** The position to send, present exactly when [send] is. */
    val fix: Fix?,
    val probeNow: Boolean,
)

data class Thresholds(
    val displacementM: Double = 75.0,
    val stillAfterMs: Long = 5 * 60_000L,
    val sendEveryMs: Long = 2 * 60_000L,
    val sendEveryM: Double = 250.0,
    /** On a motorway 250 m pass in seven seconds. */
    val sendAtMostEveryMs: Long = 30_000L,
    val sendEveryInLowPowerMs: Long = 5 * 60_000L,
    /** A less accurate position is sent only when nothing better says where the phone is. */
    val poorAboveM: Float = 200f,
    val hourlyMs: Long = 60 * 60_000L,
    val stillNetworkMs: Long = 5 * 60_000L,
    val stillCheckMs: Long = 15 * 60_000L,
    val movingNetworkMs: Long = 30_000L,
    val movingGpsMs: Long = 60_000L,
    val movingCheckMs: Long = 5 * 60_000L,
    val networkMissingAfterMs: Long = 90_000L,
    val networkPoorM: Float = 100f,
)
