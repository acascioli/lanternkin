package app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.location.LocationManager
import android.os.PowerManager
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import engine.CheckDue
import engine.DetailKey
import engine.Engine
import engine.EngineEvent
import engine.EngineState
import engine.Fix
import engine.FixReceived
import engine.Journal
import engine.LowPowerChanged
import engine.MotionSensed
import engine.PauseEnded
import engine.PauseStarted
import engine.PositionWanted
import engine.SendReason
import engine.SensingPlan
import engine.Source
import engine.Started
import kit.Place
import kit.isMyPlaceOld
import kit.replacesOnMap
import java.io.File
import java.util.Locale

/**
 * Connects the engine to the sensors of the phone. It decides nothing: it tells the engine what
 * happens, and switches on what the engine asks for. It works only while the service runs, on the
 * main thread.
 */
class Tracker(private val context: Context, folder: File) {
    var state by mutableStateOf(EngineState.STILL)
        private set

    /** My last position, for the map. It stays on this phone. */
    var myFix by mutableStateOf<Fix?>(null)
        private set

    /** It may no longer be where I am. */
    var isMyFixOld by mutableStateOf(false)
        private set
    var isRunning = false
        private set

    val journal = Journal(folder, System::currentTimeMillis)
    val compass = Compass(context)
    val alarms = Alarms(context)

    /** Called at every event, before the engine hears of it. */
    var beforeEvent: () -> Unit = {}

    /** Hands over a position to send. The phone stays awake until it calls back. */
    var send: (Fix, SendReason, isMoving: Boolean, done: () -> Unit) -> Unit = { _, _, _, done -> done() }

    /** Something about the permissions has changed. */
    var onAccessChanged: () -> Unit = {}

    private var engine = Engine()
    private val power = context.getSystemService(PowerManager::class.java)
    private val locations = LocationSource(context, ::received) { onAccessChanged() }
    private val motion = MotionSource(context) { handle(MotionSensed(sinceBoot()), "motion") }
    private var lastFixLineMs = Long.MIN_VALUE

    private val switches = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action == PowerManager.ACTION_POWER_SAVE_MODE_CHANGED) {
                handle(LowPowerChanged(sinceBoot(), power.isPowerSaveMode), "power")
            } else {
                onAccessChanged()
                // Switched on again: the others have been looking at an old position.
                if (intent.getBooleanExtra(LocationManager.EXTRA_LOCATION_ENABLED, false)) want("location")
            }
        }
    }

    /** The map is on the screen: my position is followed even when the phone is still. */
    var isMapOpen = false
        set(value) {
            if (field == value) return
            field = value
            follow()
        }

    fun start(isPaused: Boolean) {
        if (isRunning) return
        isRunning = true
        engine = Engine()
        val changes = IntentFilter(PowerManager.ACTION_POWER_SAVE_MODE_CHANGED).apply { addAction(LocationManager.MODE_CHANGED_ACTION) }
        context.registerReceiver(switches, changes, Context.RECEIVER_NOT_EXPORTED)
        engine.apply(LowPowerChanged(sinceBoot(), power.isPowerSaveMode))
        if (!motion.isAvailable) record("error", DetailKey.MESSAGE to "NoMotionSensor")
        apply(if (isPaused) PauseStarted(sinceBoot()) else Started(sinceBoot()), "start")
        follow()
    }

    /** [isBlocked]: the permission is missing. Otherwise there is nobody to tell where this phone is. */
    fun stop(isBlocked: Boolean) {
        if (isRunning) {
            isRunning = false
            context.unregisterReceiver(switches)
            reconcile(SensingPlan.OFF)
            follow()
        }
        if (!isBlocked) myFix = null
        val next = if (isBlocked) EngineState.BLOCKED else EngineState.STILL
        if (next == state) return
        state = next
        record("state")
    }

    /** Does not go through [beforeEvent], which is where a pause is found to be over. */
    fun pauseChanged(isPaused: Boolean) {
        if (isRunning) apply(if (isPaused) PauseStarted(sinceBoot()) else PauseEnded(sinceBoot()), "state")
    }

    fun check() {
        alarms.checkHasRung()
        handle(CheckDue(sinceBoot()), "check")
    }

    /** One position now, also when the phone is still. */
    fun want(why: String) = handle(PositionWanted(sinceBoot()), why)

    private fun handle(event: EngineEvent, type: String, vararg detail: Pair<DetailKey, String>) {
        if (!isRunning) return
        beforeEvent()
        apply(event, type, *detail)
    }

    private fun apply(event: EngineEvent, type: String, vararg detail: Pair<DetailKey, String>) {
        val hold = WakeHold(context, "event")
        val before = state
        val outcome = engine.apply(event)
        state = outcome.state
        if (state == EngineState.STILL && before != EngineState.STILL) checkMyFix(hasJustStopped = true)

        // With the map open they arrive every few seconds: one line in thirty is enough, unless something changed.
        val now = sinceBoot()
        if (type != "fix" || outcome.send != null || state != before || lastFixLineMs == Long.MIN_VALUE || now - lastFixLineMs >= 30_000) {
            if (type == "fix") lastFixLineMs = now
            record(type, *detail)
        }
        if (state != before && type != "state") record("state")

        reconcile(outcome.plan)
        if (outcome.probeNow) {
            val probe = WakeHold(context, "probe")
            locations.probe(probe::release)
        }
        val reason = outcome.send
        val fix = outcome.fix
        if (reason == null || fix == null) return hold.release()
        send(fix, reason, state == EngineState.MOVING, hold::release)
    }

    /** For the demonstration: a place that is not mine, and no sensor. */
    fun stand(place: Place) {
        myFix = Fix(place.lat, place.lon, accuracyM = 10f, Source.NETWORK, System.currentTimeMillis())
    }

    /** Called also as time passes: without new positions nothing else would tell. */
    fun checkMyFix(hasJustStopped: Boolean = false) {
        isMyFixOld = myFix?.let {
            isMyPlaceOld(System.currentTimeMillis() - it.atMs, isMyFixOld, state == EngineState.MOVING, hasJustStopped)
        } == true
    }

    private fun reconcile(plan: SensingPlan) {
        locations.reconcile(plan)
        motion.reconcile(plan.motionSensor)
        alarms.setCheck(plan.checkAtMs)
    }

    private fun follow() {
        val isOn = isMapOpen && isRunning
        locations.isFollowing = isOn
        compass.turn(isOn)
    }

    private fun received(fix: Fix, ageMs: Long) {
        // An answer can still come after everything was switched off.
        if (!isRunning) return
        val age = DetailKey.AGE to "${ageMs / 1_000}"
        if (ageMs > OLDEST_MS) return record("stale", age)
        if (fix.replacesOnMap(myFix)) {
            myFix = fix
            compass.place = fix
        }
        checkMyFix()
        handle(
            FixReceived(sinceBoot(), fix), "fix", DetailKey.SOURCE to fix.source.name,
            DetailKey.ACCURACY to "%.0f".format(Locale.ROOT, fix.accuracyM), age,
        )
    }

    fun record(type: String, vararg detail: Pair<DetailKey, String>) =
        journal.record(type, state, context.batteryLevel() ?: -1, context.isPlugged(), *detail)

    fun recordError(error: Exception) = record("error", DetailKey.MESSAGE to error.javaClass.simpleName)

    private companion object {
        /** Taken as new, an old position would look like a departure, or like a return. */
        const val OLDEST_MS = 60_000L
    }
}
