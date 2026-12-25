package app

import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.IBinder

/**
 * While it runs, Android lets the app read the position with the screen off, and shows a
 * notification that says so. The work itself is done by the [Tracker].
 */
class EngineService : Service() {
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        try {
            startForeground(Notices.ONGOING, model.notices.ongoing(), ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION)
        } catch (e: SecurityException) {
            return stop(e)
        } catch (e: IllegalStateException) {
            return stop(e)
        }
        // Android starts the service again by itself after taking a permission away. With the
        // approximate position still allowed, it would go on following the phone.
        if (!model.mayTrack()) return stop(null)
        model.startTracking()
        return START_STICKY
    }

    private fun stop(why: Exception?): Int {
        if (why != null) model.tracker.recordError(why)
        model.serviceRefused()
        stopSelf()
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        model.stopTracking()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    companion object {
        /** False when Android does not allow it now. */
        fun start(context: Context): Boolean = try {
            context.startForegroundService(Intent(context, EngineService::class.java))
            true
        } catch (e: IllegalStateException) {
            context.model.tracker.recordError(e)
            false
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, EngineService::class.java))
        }
    }
}
