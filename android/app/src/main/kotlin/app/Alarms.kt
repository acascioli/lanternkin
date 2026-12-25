package app

import android.annotation.SuppressLint
import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/**
 * Alarms wake a sleeping phone, and go on after Android has closed the app. The exact ones need no
 * permission of their own while the app is free from the battery limits.
 */
class Alarms(private val context: Context) {
    private val manager = context.getSystemService(AlarmManager::class.java)
    private var checkAtMs: Long? = null
    private var retryAtMs: Long? = null

    /** The next check of the engine, counted from when the phone was switched on. */
    fun setCheck(atMs: Long?) {
        if (atMs == checkAtMs) return
        checkAtMs = atMs
        set(CHECK, AlarmManager.ELAPSED_REALTIME_WAKEUP, atMs)
    }

    /** Call when the alarm has rung, so that the same one can be set again. */
    fun checkHasRung() {
        checkAtMs = null
    }

    /** The next attempt to tell the server what it has not heard yet. */
    fun setRetry(atMs: Long?) {
        if (atMs == retryAtMs) return
        retryAtMs = atMs
        set(RETRY, AlarmManager.ELAPSED_REALTIME_WAKEUP, atMs)
    }

    fun retryHasRung() {
        retryAtMs = null
    }

    /** By the clock of the phone. */
    fun setPauseEnd(atMs: Long?) = set(PAUSE_END, AlarmManager.RTC_WAKEUP, atMs)

    @SuppressLint("MissingPermission") // The question right before says whether it is allowed.
    private fun set(what: String, type: Int, atMs: Long?) {
        val intent = PendingIntent.getBroadcast(
            context, 0, Intent(context, AlarmReceiver::class.java).setAction(what),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        when {
            atMs == null -> manager.cancel(intent)
            manager.canScheduleExactAlarms() -> manager.setExactAndAllowWhileIdle(type, atMs, intent)
            else -> manager.setAndAllowWhileIdle(type, atMs, intent)
        }
    }

    companion object {
        const val CHECK = "app.CHECK"
        const val PAUSE_END = "app.PAUSE_END"
        const val RETRY = "app.RETRY"
    }
}

class AlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) = context.model.alarmRang(intent.action)
}

class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val cause = when (intent.action) {
            Intent.ACTION_BOOT_COMPLETED -> "BOOT"
            Intent.ACTION_MY_PACKAGE_REPLACED -> "UPDATE"
            else -> return
        }
        context.model.startedByAndroid(cause)
    }
}
