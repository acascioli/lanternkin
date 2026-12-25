package app

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.widget.Toast
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.sp
import androidx.core.net.toUri
import kit.Navigator

/** The ones on this phone whose name Lanternkin knows. */
fun Context.navigators() = Navigator.entries.filter { app ->
    val name = app.packageName ?: return@filter false
    try {
        packageManager.getApplicationInfo(name, 0).enabled
    } catch (_: PackageManager.NameNotFoundException) {
        false
    }
}

val Navigator.title
    get() = when (this) {
        Navigator.GOOGLE_MAPS -> "Google Maps"
        Navigator.WAZE -> "Waze"
        Navigator.HERE_WEGO -> "HERE WeGo"
        Navigator.OTHER -> say("Un'altra app", "Another app")
    }

/** Null when there is a choice to make. */
fun Context.navigatorFor(chosen: Navigator?): Navigator? {
    val here = navigators()
    return if (here.isEmpty()) Navigator.OTHER else chosen?.takeIf { it in here }
}

/** Opens the app with the place, never with the name of the person. */
fun Context.go(app: Navigator, latE7: Int, lonE7: Int) {
    val open = Intent(Intent.ACTION_VIEW, app.directions(latE7, lonE7).toUri())
    if (app == Navigator.OTHER) {
        if (packageManager.queryIntentActivities(open, 0).isNotEmpty()) return startActivity(Intent.createChooser(open, null))
        val text = say(
            "Su questo telefono non c'è un'app di mappe. Installane una e riprova.",
            "This phone has no maps app. Install one and try again.",
        )
        return Toast.makeText(this, text, Toast.LENGTH_LONG).show()
    }
    try {
        // Only that app: one of the links is also a page, and the place would reach a site.
        startActivity(open.setPackage(app.packageName))
    } catch (_: ActivityNotFoundException) {
        go(Navigator.OTHER, latE7, lonE7)
    }
}

@Composable
fun NavigatorQuestion(close: () -> Unit, choose: (Navigator) -> Unit) {
    val options = LocalContext.current.navigators() + Navigator.OTHER
    AlertDialog(
        close, confirmButton = { TextButton(close) { Text(say("Annulla", "Cancel"), style = Letters.strong) } },
        title = { Text(say("Con quale app?", "With which app?"), style = theme.title(22.sp)) },
        text = {
            Column {
                for (app in options) {
                    TextButton({ close(); choose(app) }, Modifier.fillMaxWidth()) {
                        Text(app.title, Modifier.fillMaxWidth(), color = theme.ink, style = Letters.body, textAlign = TextAlign.Start)
                    }
                }
            }
        },
        containerColor = theme.sheet,
    )
}
