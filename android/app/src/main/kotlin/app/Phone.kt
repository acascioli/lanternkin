package app

import android.Manifest.permission.ACCESS_BACKGROUND_LOCATION
import android.Manifest.permission.ACCESS_COARSE_LOCATION
import android.Manifest.permission.ACCESS_FINE_LOCATION
import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager.PERMISSION_GRANTED
import android.location.LocationManager
import android.os.BatteryManager
import android.os.PowerManager
import android.os.SystemClock
import kit.Permissions

/** Milliseconds since the phone was switched on. They also pass while it sleeps, whatever happens to its clock. */
fun sinceBoot() = SystemClock.elapsedRealtime()

fun Context.isGranted(permission: String) = checkSelfPermission(permission) == PERMISSION_GRANTED

fun Context.readPermissions(): Permissions {
    val isPrecise = isGranted(ACCESS_FINE_LOCATION)
    return Permissions(
        location = when {
            !isPrecise && !isGranted(ACCESS_COARSE_LOCATION) -> Permissions.Location.NEVER
            isGranted(ACCESS_BACKGROUND_LOCATION) -> Permissions.Location.ALWAYS
            else -> Permissions.Location.WHILE_USING
        },
        isPrecise = isPrecise,
        isLocationOn = getSystemService(LocationManager::class.java).isLocationEnabled,
        isBatteryFree = getSystemService(PowerManager::class.java).isIgnoringBatteryOptimizations(packageName),
    )
}

/** Null when the phone does not know. */
fun Context.batteryLevel(): Int? =
    getSystemService(BatteryManager::class.java).getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY).takeIf { it in 0..100 }

/** `BatteryManager.isCharging` is false on the cable while the level does not rise. */
fun Context.isPlugged(): Boolean {
    val status = registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
    return (status?.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) ?: 0) != 0
}

/** Keeps the phone awake for one piece of work, never for long: Android ends it by itself. */
class WakeHold(context: Context, work: String) {
    @SuppressLint("WakelockTimeout") // Lint does not see that the time comes from a constant.
    private val lock = context.getSystemService(PowerManager::class.java)
        .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "lanternkin:$work")
        .apply { setReferenceCounted(false); acquire(LONGEST_MS) }

    fun release() {
        if (lock.isHeld) lock.release()
    }

    private companion object {
        const val LONGEST_MS = 40_000L
    }
}
