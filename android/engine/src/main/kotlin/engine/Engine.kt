package engine

import engine.EngineState.BLOCKED
import engine.EngineState.MOVING
import engine.EngineState.PAUSED
import engine.EngineState.STILL

/**
 * The only place that decides whether the phone is moving. It makes no system
 * calls: events go in, and the outcome says what to switch on and what to send.
 */
class Engine(val thresholds: Thresholds = Thresholds()) {
    private var paused = false
    private var granted = true
    private var moving = false
    private var lowPower = false

    /** Last place reached by a real displacement, and when. */
    private var reference: Fix? = null
    private var referenceAtMs = 0L

    private var movingSinceMs = 0L
    private var departurePending = false

    /** The next position goes even if the phone has not moved. */
    private var isWanted = false
    private var gpsSinceMs: Long? = null

    /** Last position worth sending received during the current movement. */
    private var lastFix: Fix? = null

    /** The periodic check is counted from here: the last one, or the last change of state. */
    private var checkBaseMs = 0L

    private var lastSent: Fix? = null
    private var lastSentAtMs = 0L

    private var lastNetwork: Fix? = null
    private var lastNetworkAtMs = 0L

    private val state: EngineState
        get() = when {
            paused -> PAUSED
            !granted -> BLOCKED
            moving -> MOVING
            else -> STILL
        }

    fun apply(event: EngineEvent): Outcome {
        val now = event.nowMs
        val before = state
        var send: SendReason? = null
        var probe = false
        when (event) {
            is PauseStarted -> { reset(); paused = true }
            is PauseEnded -> if (paused) { paused = false; probe = granted }
            is PermissionChanged -> if (granted != event.granted) {
                reset()
                granted = event.granted
                probe = granted && !paused
            }
            is Started -> if (isActive()) { reset(); probe = true }
            is MotionSensed -> if (state == STILL) {
                startMoving(now)
                departurePending = true
                probe = true
            }
            is CheckDue -> when (state) {
                STILL -> probe = true
                MOVING -> if (hasSettled(now) && !needsGpsFirst(now)) send = settle(now, lastFix)
                else -> Unit
            }
            is PositionWanted -> if (state == STILL) { isWanted = true; probe = true }
            is FixReceived -> if (isActive()) send = onFix(now, event.fix)
            is LowPowerChanged -> lowPower = event.on
        }
        if (state != before || event is CheckDue || event is Started) checkBaseMs = now
        return Outcome(state, plan(now), send, if (send == null) null else lastSent, probe)
    }

    private fun onFix(now: Long, fix: Fix): SendReason? {
        if (fix.source == Source.NETWORK) {
            lastNetwork = fix
            lastNetworkAtMs = now
        }
        return if (moving) whileMoving(now, fix) else whileStill(now, fix)
    }

    private fun whileStill(now: Long, fix: Fix): SendReason? {
        val anchor = reference
        return when {
            anchor == null -> { setReference(now, fix); sent(SendReason.START, now, fix) }
            isDisplaced(anchor, fix) -> {
                startMoving(now)
                setReference(now, fix)
                lastFix = fix
                sent(SendReason.DEPARTURE, now, fix)
            }
            // The others are looking at a wide circle, and a departure would be measured from it.
            isPoor(anchor) && !isPoor(fix) -> { setReference(now, fix); sent(SendReason.START, now, fix) }
            isWanted || now - lastSentAtMs >= thresholds.hourlyMs -> sent(SendReason.HOURLY, now, fix)
            // A periodic signal, or an answer, may have left with a poor position too.
            lastSent?.let(::isPoor) == true && !isPoor(fix) -> sent(SendReason.HOURLY, now, fix)
            else -> null
        }
    }

    private fun whileMoving(now: Long, fix: Fix): SendReason? {
        if (!isWorthSending(fix)) return if (hasSettled(now)) settle(now, lastFix) else null
        lastFix = fix
        val previous = reference
        if (previous == null || isDisplaced(previous, fix)) {
            setReference(now, fix)
        } else if (hasSettled(now)) {
            return settle(now, fix)
        }
        if (departurePending) {
            departurePending = false
            return sent(SendReason.DEPARTURE, now, fix)
        }
        return if (isDue(now, fix)) sent(SendReason.MOVING, now, fix) else null
    }

    /**
     * Right after a departure any position will do. Later a poor one must at
     * least show a different place from the one the others already see.
     */
    private fun isWorthSending(fix: Fix): Boolean {
        val last = lastSent
        return !isPoor(fix) || departurePending || last == null || isDisplaced(last, fix)
    }

    private fun isDue(now: Long, fix: Fix): Boolean {
        val last = lastSent ?: return true
        if (isPoor(last) && !isPoor(fix)) return true
        val elapsed = now - lastSentAtMs
        if (lowPower) return elapsed >= thresholds.sendEveryInLowPowerMs
        return elapsed >= thresholds.sendEveryMs ||
            elapsed >= thresholds.sendAtMostEveryMs && distanceM(last, fix) >= thresholds.sendEveryM
    }

    private fun isPoor(fix: Fix) = fix.accuracyM > thresholds.poorAboveM

    /** Ends the movement. Without any position there is nothing to send. */
    private fun settle(now: Long, fix: Fix?): SendReason? {
        moving = false
        departurePending = false
        if (fix == null) return null
        setReference(now, fix)
        return sent(SendReason.ARRIVAL, now, fix)
    }

    private fun startMoving(now: Long) {
        moving = true
        movingSinceMs = now
        referenceAtMs = now
        departurePending = false
        gpsSinceMs = null
        lastFix = null
    }

    private fun sent(reason: SendReason, now: Long, fix: Fix): SendReason {
        lastSent = fix
        lastSentAtMs = now
        isWanted = false
        return reason
    }

    private fun setReference(now: Long, fix: Fix) {
        reference = fix
        referenceAtMs = now
    }

    private fun isDisplaced(from: Fix, to: Fix): Boolean =
        distanceM(from, to) > maxOf(thresholds.displacementM, (from.accuracyM + to.accuracyM).toDouble())

    private fun hasSettled(now: Long) = now - referenceAtMs >= thresholds.stillAfterMs

    private fun isActive() = granted && !paused

    private fun reset() {
        moving = false
        isWanted = false
        departurePending = false
        reference = null
        lastFix = null
        lastSent = null
        lastNetwork = null
    }

    private fun plan(now: Long): SensingPlan = when (state) {
        PAUSED, BLOCKED -> SensingPlan.OFF
        STILL -> SensingPlan(thresholds.stillNetworkMs, null, motionSensor = true, checkBaseMs + thresholds.stillCheckMs)
        MOVING -> {
            val gps = needsGps(now)
            if (!gps) gpsSinceMs = null else if (gpsSinceMs == null) gpsSinceMs = now
            val periodic = checkBaseMs + thresholds.movingCheckMs
            SensingPlan(
                networkEveryMs = thresholds.movingNetworkMs,
                gpsEveryMs = if (gps) thresholds.movingGpsMs else null,
                motionSensor = false,
                // Without this, silence from the network would go unnoticed until the periodic check.
                checkAtMs = if (gps) periodic else minOf(periodic, networkMissingAtMs()),
            )
        }
    }

    /** Silence from the network says nothing about standing still, until GPS has had its chance. */
    private fun needsGpsFirst(now: Long): Boolean {
        val since = gpsSinceMs
        return needsGps(now) && (since == null || now - since < thresholds.networkMissingAfterMs)
    }

    private fun networkMissingAtMs() = maxOf(lastNetworkAtMs, movingSinceMs) + thresholds.networkMissingAfterMs + 1

    /**
     * While still, network fixes are minutes apart, so their age says nothing at
     * departure: the wait is counted from there, unless no network fix ever came.
     */
    private fun needsGps(now: Long): Boolean {
        val network = lastNetwork ?: return true
        return now >= networkMissingAtMs() || network.accuracyM > thresholds.networkPoorM
    }
}
