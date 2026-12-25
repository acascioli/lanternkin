package app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import app.porchlightmap.mobile.R
import kit.SharingState
import kit.UNTIL_RESUMED

/** What Lanternkin writes outside its own screens. Never a place, and never a name. */
class Notices(private val context: Context, private val model: () -> AppModel) {
    private val manager = context.getSystemService(NotificationManager::class.java)

    val areAllowed get() = manager.areNotificationsEnabled()

    /** Android wants it on show for as long as the position is read. */
    fun ongoing(): Notification {
        makeChannels()
        val sharing = model().sharingStatus
        val until = sharing.pausedUntil?.takeIf { it != UNTIL_RESUMED }
        val (title, text) = when (sharing.state) {
            SharingState.PAUSED -> say("In pausa", "Paused") + until?.let { " " + Words.at().until(it) }.orEmpty() to
                if (sharing.mayStillBeVisible) {
                    say("Il server non lo sa ancora.", "The server does not know yet.")
                } else {
                    say("Nessuno vede dove sei.", "Nobody sees where you are.")
                }
            SharingState.BLOCKED -> say("Posizione spenta", "Location off") to say("Gli altri non ti vedono.", "The others cannot see you.")
            SharingState.ACTIVE -> say("La luce è accesa", "The light is on") to when (val count = model().watcherCount) {
                0 -> say("Non ti vede ancora nessuno.", "Nobody sees you yet.")
                1 -> say("Una persona vede dove sei.", "One person sees where you are.")
                else -> say("$count persone vedono dove sei.", "$count people see where you are.")
            }
        }
        return builder(SHARING, title, text).setOngoing(true).setShowWhen(false).build()
    }

    fun refreshOngoing() {
        if (model().tracker.isRunning) manager.notify(ONGOING, ongoing())
    }

    fun tellOutage(title: String, text: String) = tell(OUTAGE, title, text)

    fun tellBlocked() = tell(
        STOPPED, say("Lanternkin non può più leggere la posizione", "Lanternkin can no longer read your location"),
        if (model().sharingStatus.mayStillBeVisible) {
            say("Gli altri vedono ancora la tua ultima posizione. Tocca per sistemare.", "The others still see your last location. Tap to fix it.")
        } else {
            say("Gli altri non ti vedono e tu non vedi loro. Tocca per sistemare.", "The others cannot see you, and you cannot see them. Tap to fix it.")
        },
    )

    fun tellStopped() = tell(
        STOPPED, say("Android ha fermato Lanternkin", "Android stopped Lanternkin"),
        say(
            "Gli altri vedono la tua ultima posizione, che invecchia. Tocca per riprendere.",
            "The others see your last location, which grows old. Tap to resume.",
        ),
    )

    private fun tell(id: Int, title: String, text: String) {
        makeChannels()
        manager.notify(id, builder(PROBLEMS, title, text).setAutoCancel(true).build())
    }

    fun forget(id: Int) = manager.cancel(id)

    /** The names of the channels are read in the settings of the phone, so they follow the language. */
    private fun makeChannels() {
        val sharing = NotificationChannel(SHARING, say("Condivisione attiva", "Sharing is on"), NotificationManager.IMPORTANCE_LOW)
        sharing.setShowBadge(false)
        val problems = NotificationChannel(PROBLEMS, say("Problemi", "Problems"), NotificationManager.IMPORTANCE_DEFAULT)
        manager.createNotificationChannels(listOf(sharing, problems))
    }

    private fun builder(channel: String, title: String, text: String): Notification.Builder {
        val open = PendingIntent.getActivity(
            context, 0, Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK), PendingIntent.FLAG_IMMUTABLE,
        )
        return Notification.Builder(context, channel)
            .setSmallIcon(R.drawable.notice)
            .setColor(context.getColor(R.color.night))
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(Notification.BigTextStyle().bigText(text))
            .setContentIntent(open)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
    }

    companion object {
        const val ONGOING = 1
        const val OUTAGE = 2
        const val STOPPED = 3
        private const val SHARING = "sharing"
        private const val PROBLEMS = "problems"
    }
}
