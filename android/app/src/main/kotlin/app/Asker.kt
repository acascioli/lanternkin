package app

import android.Manifest.permission.ACCESS_BACKGROUND_LOCATION
import android.Manifest.permission.ACCESS_COARSE_LOCATION
import android.Manifest.permission.ACCESS_FINE_LOCATION
import android.Manifest.permission.POST_NOTIFICATIONS
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import androidx.activity.ComponentActivity
import androidx.activity.result.contract.ActivityResultContracts.RequestMultiplePermissions
import androidx.compose.runtime.staticCompositionLocalOf
import kit.Permissions
import kit.Trouble

/**
 * Asks Android for what the app needs, or opens the page where it can be changed. The answers are
 * read again when the screen comes back in front.
 */
class Asker(private val activity: ComponentActivity, private val model: AppModel) {
    private val choices = model.choices
    private val question = activity.registerForActivityResult(RequestMultiplePermissions()) {
        model.checkPermissions()
        model.readNotifications()
    }

    /** What Android calls "all the time", in its own words and in the language of the phone. */
    val always get() = activity.packageManager.backgroundPermissionOptionLabel.toString()

    /** Android asks twice at most. After that the answer can only be changed in its settings. */
    val canAskLocation
        get() = when (model.permissions.location) {
            Permissions.Location.NEVER -> !choices.hasAskedLocation || canAskAgain(ACCESS_COARSE_LOCATION)
            Permissions.Location.WHILE_USING -> !choices.hasAskedAlways || canAskAgain(ACCESS_BACKGROUND_LOCATION)
            Permissions.Location.ALWAYS -> false
        }

    /** "All the time" cannot be asked together with the rest: Android wants two steps. */
    fun askLocation() {
        if (model.permissions.location == Permissions.Location.NEVER) {
            choices.hasAskedLocation = true
            question.launch(arrayOf(ACCESS_FINE_LOCATION, ACCESS_COARSE_LOCATION))
        } else {
            choices.hasAskedAlways = true
            question.launch(arrayOf(ACCESS_BACKGROUND_LOCATION))
        }
    }

    fun askBattery() = open(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, me)

    fun askNotifications() {
        choices.hasAskedNotifications = true
        question.launch(arrayOf(POST_NOTIFICATIONS))
    }

    fun fix(remedy: Trouble.Remedy) = when (remedy) {
        Trouble.Remedy.APP_SETTINGS -> when {
            canAskLocation -> askLocation()
            !model.permissions.isPrecise && canAskAgain(ACCESS_FINE_LOCATION) ->
                question.launch(arrayOf(ACCESS_FINE_LOCATION, ACCESS_COARSE_LOCATION))
            else -> openAppSettings()
        }
        Trouble.Remedy.LOCATION_SETTINGS -> open(Settings.ACTION_LOCATION_SOURCE_SETTINGS)
        Trouble.Remedy.BATTERY -> askBattery()
        Trouble.Remedy.INVITE -> Unit
    }

    fun openAppSettings() = open(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, me)

    fun openNotificationSettings() = start(
        Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, activity.packageName),
    )

    private val me get() = Uri.fromParts("package", activity.packageName, null)

    private fun canAskAgain(permission: String) = activity.shouldShowRequestPermissionRationale(permission)

    private fun open(page: String, about: Uri? = null) = start(Intent(page, about))

    private fun start(intent: Intent) = try {
        activity.startActivity(intent)
    } catch (_: ActivityNotFoundException) {
        // A phone without that page: the general settings are always there.
        activity.startActivity(Intent(Settings.ACTION_SETTINGS))
    }
}

val LocalAsker = staticCompositionLocalOf<Asker> { error("Only inside the activity") }
