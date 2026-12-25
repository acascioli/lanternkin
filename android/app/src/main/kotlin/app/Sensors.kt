package app

import android.annotation.SuppressLint
import android.content.Context
import android.hardware.GeomagneticField
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.hardware.TriggerEvent
import android.hardware.TriggerEventListener
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.location.LocationManager.GPS_PROVIDER
import android.location.LocationManager.NETWORK_PROVIDER
import android.location.LocationRequest
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import engine.Fix
import engine.SensingPlan
import engine.Source
import kit.Facing
import kit.headingOf

/** The position as Android gives it, without Google. Everything arrives on the main thread. */
@SuppressLint("MissingPermission") // A missing permission is reported through onDenied.
class LocationSource(
    private val context: Context,
    private val onFix: (Fix, ageMs: Long) -> Unit,
    private val onDenied: () -> Unit,
) {
    private val manager = context.getSystemService(LocationManager::class.java)
    private val running = mutableMapOf<String, Pair<LocationRequest, LocationListener>>()
    private var isProbing = false
    private var plan = SensingPlan.OFF

    /** The map is on the screen: my place is followed closely, whatever the engine wants. */
    var isFollowing = false
        set(value) {
            if (field == value) return
            field = value
            reconcile(plan)
        }

    fun reconcile(plan: SensingPlan) {
        this.plan = plan
        for ((provider, everyMs) in listOf(NETWORK_PROVIDER to plan.networkEveryMs, GPS_PROVIDER to plan.gpsEveryMs)) {
            keep(provider, if (isFollowing) FOLLOWING else everyMs?.let { request(it) })
        }
    }

    /** One fresh position within 25 seconds: from the network first, from GPS if that is missing or poor. */
    fun probe(done: () -> Unit) {
        if (isProbing) return done()
        isProbing = true
        val finish = { isProbing = false; done() }
        ask(NETWORK_PROVIDER, NETWORK_PROBE_MS) { network ->
            if (network != null && network.hasAccuracy() && network.accuracy <= POOR_M) {
                finish()
            } else {
                ask(GPS_PROVIDER, GPS_PROBE_MS) { finish() }
            }
        }
    }

    private fun keep(provider: String, wanted: LocationRequest?) {
        if (running[provider]?.first == wanted) return
        running.remove(provider)?.let { (_, listener) -> manager.removeUpdates(listener) }
        if (wanted == null || provider !in manager.allProviders) return
        val listener = LocationListener(::received)
        guarded {
            manager.requestLocationUpdates(provider, wanted, context.mainExecutor, listener)
            running[provider] = wanted to listener
        }
    }

    private fun ask(provider: String, limitMs: Long, then: (Location?) -> Unit) {
        if (provider !in manager.allProviders || !manager.isProviderEnabled(provider)) return then(null)
        val isAsked = guarded {
            manager.getCurrentLocation(provider, request(0, limitMs), null, context.mainExecutor) { location ->
                location?.let(::received)
                then(location)
            }
        }
        if (!isAsked) then(null)
    }

    private fun request(everyMs: Long, limitMs: Long? = null) = LocationRequest.Builder(everyMs)
        .setQuality(LocationRequest.QUALITY_BALANCED_POWER_ACCURACY)
        .apply { if (limitMs != null) setDurationMillis(limitMs) }
        .build()

    private fun guarded(call: () -> Unit): Boolean = try {
        call()
        true
    } catch (_: SecurityException) {
        context.mainExecutor.execute(onDenied)
        false
    }

    private fun received(location: Location) {
        // By the clock of the phone, like every other time: the one of the satellites can be another.
        val ageMs = maxOf(0, location.elapsedRealtimeAgeMillis)
        val fix = Fix(
            lat = location.latitude, lon = location.longitude,
            accuracyM = if (location.hasAccuracy()) location.accuracy else UNKNOWN_ACCURACY_M,
            source = if (location.provider == GPS_PROVIDER) Source.GPS else Source.NETWORK,
            atMs = System.currentTimeMillis() - ageMs,
        )
        onFix(fix, ageMs)
    }

    private companion object {
        const val NETWORK_PROBE_MS = 10_000L
        const val GPS_PROBE_MS = 15_000L
        const val POOR_M = 100f
        const val UNKNOWN_ACCURACY_M = 1_000f
        val FOLLOWING: LocationRequest = LocationRequest.Builder(3_000).setQuality(LocationRequest.QUALITY_HIGH_ACCURACY).build()
    }
}

/** The sensor of significant motion speaks once, and must then be armed again. */
class MotionSource(context: Context, private val onMotion: () -> Unit) {
    private val manager = context.getSystemService(SensorManager::class.java)
    private val sensor = manager.getDefaultSensor(Sensor.TYPE_SIGNIFICANT_MOTION)
    private var isArmed = false

    val isAvailable get() = sensor != null

    private val listener = object : TriggerEventListener() {
        override fun onTrigger(event: TriggerEvent?) {
            isArmed = false
            onMotion()
        }
    }

    fun reconcile(wanted: Boolean) {
        if (sensor == null || wanted == isArmed) return
        if (wanted) {
            isArmed = manager.requestTriggerSensor(listener, sensor)
        } else {
            manager.cancelTriggerSensor(listener, sensor)
            isArmed = false
        }
    }
}

/** Where the phone points, only while the map is open. It stays on this phone. */
class Compass(context: Context) : SensorEventListener {
    /** On its own, because it changes many times a second: only what draws it is drawn again. */
    var facing by mutableStateOf<Facing?>(null)
        private set

    /** From where it is looked at: the needle of a compass does not point exactly to the north. */
    var place: Fix? = null

    private val manager = context.getSystemService(SensorManager::class.java)
    private val sensor = manager.getDefaultSensor(Sensor.TYPE_ROTATION_VECTOR)
    private val rotation = FloatArray(9)

    fun turn(on: Boolean) {
        if (on && sensor != null) {
            manager.registerListener(this, sensor, SensorManager.SENSOR_DELAY_UI)
        } else {
            manager.unregisterListener(this)
            facing = null
        }
    }

    override fun onSensorChanged(event: SensorEvent) {
        SensorManager.getRotationMatrixFromVector(rotation, event.values)
        val north = headingOf(rotation) + declination()
        // The fifth number, when there is one, is how wrong it can be.
        val accuracy = event.values.getOrNull(4)?.takeIf { it >= 0 }?.let { Math.toDegrees(it.toDouble()) } ?: UNKNOWN_ACCURACY
        facing = Facing.of((north + 360) % 360, accuracy, facing)
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit

    private fun declination(): Double {
        val fix = place ?: return 0.0
        return GeomagneticField(fix.lat.toFloat(), fix.lon.toFloat(), 0f, System.currentTimeMillis()).declination.toDouble()
    }

    private companion object {
        const val UNKNOWN_ACCURACY = 30.0
    }
}
