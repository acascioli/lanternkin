package app

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleResumeEffect
import kit.Figure
import kit.Language
import kit.Navigator
import java.io.IOException

@Composable
fun SettingsPage() {
    val model = LocalModel.current
    val route = LocalRoute.current
    val asker = LocalAsker.current
    val context = LocalContext.current
    val choices = model.choices
    val lock = LocalLock.current
    var isLeaving by remember { mutableStateOf(false) }
    var hasFailed by remember { mutableStateOf(false) }
    var navigators by remember { mutableStateOf(emptyList<Navigator>()) }
    LifecycleResumeEffect(Unit) {
        navigators = context.navigators()
        onPauseOrDispose {}
    }

    Page(say("Impostazioni", "Settings"), route::back, leaveLabel = say("Torna alla mappa", "Back to the map")) {
        ThemePreview(model.myFigure)
        Column {
            Row(say("Il tuo personaggio", "Your character"), model.myFigure?.title ?: say("Iniziale", "Initial")) { route.open(Destination.FIGURE) }
            Divider()
            Choice(
                say("Aspetto", "Appearance"),
                when {
                    choices.isEye -> say("Il tema Occhio è sempre scuro.", "The Eye theme is always dark.")
                    choices.appearance == Choices.Appearance.SYSTEM -> say("Segue l'aspetto del telefono.", "Follows the appearance of the phone.")
                    else -> say("Solo per Lanternkin.", "Only for Lanternkin.")
                },
                choices.appearance,
                listOf(
                    Choices.Appearance.SYSTEM to say("Sistema", "System"), Choices.Appearance.LIGHT to say("Chiaro", "Light"),
                    Choices.Appearance.DARK to say("Scuro", "Dark"),
                ),
                isEnabled = !choices.isEye,
            ) {
                choices.appearance = it
                context.applyAppearance(choices)
            }
            Divider()
            Toggle(
                say("Tema Occhio", "Eye theme"),
                say(
                    "I fuochi al posto delle lampade, e l'occhio che segue chi cerchi.",
                    "Fires instead of lamps, and the eye that follows whoever you look for.",
                ),
                choices.isEye,
            ) {
                choices.isEye = it
                context.applyAppearance(choices)
            }
            if (choices.isEye) {
                Divider()
                Toggle(
                    say("Animazione dell'occhio", "Eye animation"),
                    if (choices.eyeMoves) {
                        say("Si ferma con il risparmio energetico e senza animazioni.", "Stops with Battery Saver and with animations removed.")
                    } else {
                        say("L'occhio resta fermo, ma guarda chi scegli.", "The eye stays still, but looks at whoever you choose.")
                    },
                    choices.eyeMoves,
                ) { choices.eyeMoves = it }
            }
            Divider()
            Choice(
                say("Dettaglio della mappa", "Map detail"),
                if (choices.isMapDetailed && model.isDemo) {
                    // The map inside the app has no house numbers.
                    say("Con edifici, attività e fermate.", "With buildings, shops and stops.")
                } else if (choices.isMapDetailed) {
                    say(
                        "Con edifici, attività e fermate. Avvicinando la mappa compaiono anche i numeri civici.",
                        "With buildings, shops and stops. Zoom in to see house numbers too.",
                    )
                } else {
                    say("Strade, nomi, acqua e parchi.", "Streets, names, water and parks.")
                },
                choices.isMapDetailed, listOf(false to say("Essenziale", "Essential"), true to say("Dettagliata", "Detailed")),
            ) { choices.isMapDetailed = it }
            if (navigators.isNotEmpty()) {
                Divider()
                // An app that is no longer on the phone is not a choice.
                val chosen = choices.navigator?.takeIf { it in navigators }
                Choice(
                    say("Navigatore", "Navigation app"),
                    if (chosen == null) {
                        say(
                            "Lo scegli quando tocchi Indicazioni.",
                            "You choose it when you tap Directions.",
                        )
                    } else {
                        say("Si apre quando tocchi Indicazioni.", "Opens when you tap Directions.")
                    },
                    chosen, listOf<Pair<Navigator?, String>>(null to say("Chiedi ogni volta", "Ask every time")) + navigators.map { it to it.title },
                ) { choices.navigator = it }
            }
            Divider()
            Choice(
                say("Lingua", "Language"),
                if (Words.choice == null) say("Segue la lingua del telefono.", "Follows the language of the phone.")
                else say("Solo per Lanternkin.", "Only for Lanternkin."),
                Words.choice, listOf(null to say("Automatica", "Automatic"), Language.ITALIAN to "Italiano", Language.ENGLISH to "English"),
            ) {
                Words.choose(it, context)
                model.languageChanged()
            }
            Divider()
            // These need a phone that really shares.
            if (!model.isDemo) {
                Toggle(
                    say("Blocca Lanternkin", "Lock Lanternkin"),
                    if (lock.needsPin) {
                        say("Prima imposta un blocco schermo nelle impostazioni del telefono.", "First set a screen lock in the settings of the phone.")
                    } else {
                        say(
                            "Chiede l'impronta o il PIN del telefono. La tua posizione continua ad aggiornarsi.",
                            "Asks for your fingerprint or the PIN of the phone. Your location keeps updating.",
                        )
                    },
                    lock.isOn, lock::turn,
                )
                Divider()
                Row(say("Avvisi", "Notifications"), model.notifications.text) {
                    if (model.notifications == AppModel.NotificationAccess.NOT_ASKED) asker.askNotifications() else asker.openNotificationSettings()
                }
                Divider()
                Row(say("Stato dell'app", "App status"), thingsToFix(model.troubles.size), hasDot = model.troubles.isNotEmpty()) {
                    route.open(Destination.STATUS)
                }
                Divider()
            }
            Row(say("Chi mi vede", "Who sees me"), watcherCount(model)) { route.open(Destination.WATCHERS) }
            Divider()
            if (!model.isDemo) {
                Row(say("Aggiungi una persona", "Add a person")) { route.pairing = PairingStart.MY_CODE }
                Divider()
            }
            Row(say("Informativa", "Privacy")) { route.open(Destination.PRIVACY) }
            Divider()
            Row(say("Licenze", "Licenses")) { route.open(Destination.LICENSES) }
            Divider()
            if (model.isDemo) {
                Row(say("Esci dalla prova", "Leave the trial"), onClick = route.leaveDemo)
            } else {
                Row(say("Cancella questo telefono", "Delete this phone"), color = theme.danger) { isLeaving = true }
            }
        }
        if (hasFailed) {
            ProblemCard(
                say(
                    "Non è stato cancellato niente: il telefono non riesce a salvare. Sbloccalo, libera un po' di spazio e riprova.",
                    "Nothing was deleted: the phone cannot save. Unlock it, free up some space and try again.",
                ),
            )
        }
    }
    if (isLeaving) {
        Question(
            say("Cancellare questo telefono?", "Delete this phone?"),
            say(
                "Nessuno ti vedrà più e tu non vedrai più nessuno. Lanternkin si svuota e le tue posizioni vengono tolte dal server. " +
                    "Per ricominciare serve di nuovo un codice, di persona.",
                "Nobody will see you any more and you will see nobody. Lanternkin is emptied and your locations are removed from the server. " +
                    "To start again you need a code once more, in person.",
            ),
            say("Cancella", "Delete"),
            onYes = {
                isLeaving = false
                hasFailed = try {
                    model.erasePhone()
                    false
                } catch (_: IOException) {
                    true
                }
            },
            onNo = { isLeaving = false },
        )
    }
}

private fun watcherCount(model: AppModel): String {
    if (model.isHidden && !model.sharingStatus.mayStillBeVisible) return say("Adesso nessuno", "Nobody now")
    return when (val count = model.watcherCount) {
        0 -> say("Nessuno", "Nobody")
        1 -> say("1 persona", "1 person")
        else -> say("$count persone", "$count people")
    }
}

val AppModel.NotificationAccess.text
    get() = when (this) {
        AppModel.NotificationAccess.NOT_ASKED -> say("Da chiedere", "Not asked yet")
        AppModel.NotificationAccess.ALLOWED -> say("Permessi", "Allowed")
        AppModel.NotificationAccess.REFUSED -> say("Spenti", "Off")
    }

/** A piece of the map in the chosen theme, with somebody on it. */
@Composable
private fun ThemePreview(figure: Figure?) {
    val theme = theme
    BoxWithConstraints(
        Modifier.fillMaxWidth().height(150.dp).clip(RoundedCornerShape(22.dp)).background(theme.land).clearAndSetSemantics {}.drawBehind {
            val (w, h) = size
            val river = Path().apply {
                moveTo(-10f, h * 0.8f)
                cubicTo(w * 0.3f, h * 0.55f, w * 0.6f, h * 0.95f, w + 10, h * 0.62f)
            }
            val water = if (theme.isEye) Color(0xFF141B24) else if (theme.isDark) Color(0xFF0A1728) else Color(0xFFA5CDE2)
            drawPath(river, water, style = Stroke(20.dp.toPx()))
            val street = if (theme.isEye) Color(0xFF4B4041) else if (theme.isDark) Color(0xFF2C4462) else Color.White
            for (x in listOf(0.12f, 0.36f, 0.62f, 0.88f)) drawLine(street, Offset(w * x, -10f), Offset(w * (x + 0.05f), h + 10), 5.dp.toPx())
            drawLine(street, Offset(-10f, h * 0.42f), Offset(w + 10, h * 0.28f), 5.dp.toPx())
        },
    ) {
        if (theme.isEye) StillEye(DpOffset(maxWidth / 2, maxHeight * 0.36f), 44.dp, DpOffset(maxWidth * 0.28f, maxHeight * 0.3f))
        PreviewSpot(maxWidth * 0.24f, maxHeight * 0.6f) {
            if (figure == null) {
                Lamp("A", isLit = true, size = 38.dp, isOnMap = true)
            } else {
                Miniature(
                    figure, isLit = true, 59.dp,
                    Modifier.offset(y = Miniature.height(59.dp) / 2 - Miniature.ground(59.dp)).requiredSize(59.dp, Miniature.height(59.dp)),
                )
            }
        }
        PreviewSpot(maxWidth * 0.78f, maxHeight * 0.56f) { Lamp("M", isLit = true, size = 38.dp, isOnMap = true) }
    }
}

/** Somebody with the light around them. The middle of the light is at [x] and [y]. */
@Composable
private fun PreviewSpot(x: Dp, y: Dp, content: @Composable () -> Unit) =
    Box(Modifier.offset(x - 37.dp, y - 37.dp).size(74.dp).background(theme.halo.copy(alpha = 0.3f), CircleShape), Alignment.Center) { content() }

// Rows

@Composable
private fun Row(title: String, value: String = "", hasDot: Boolean = false, color: Color = theme.ink, onClick: () -> Unit) = Row(
    Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = onClick).heightIn(min = 56.dp).padding(vertical = 8.dp),
    Arrangement.spacedBy(10.dp), Alignment.CenterVertically,
) {
    RowOrColumn(Modifier.weight(1f), below = 2.dp, grows = { it == 0 }) {
        Text(title, color = color, style = Letters.strong)
        if (value.isNotEmpty()) {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                if (hasDot) Box(Modifier.size(10.dp).background(Theme.WARNING, CircleShape))
                Soft(value, style = Letters.small)
            }
        }
    }
    Sign(Icons.next, color = theme.soft, size = 20.dp)
}

@Composable
private fun Toggle(title: String, detail: String, isOn: Boolean, change: (Boolean) -> Unit) = Row(
    Modifier.fillMaxWidth().toggleable(isOn, role = Role.Switch, onValueChange = change).heightIn(min = 72.dp).padding(vertical = 12.dp),
    Arrangement.spacedBy(14.dp), Alignment.CenterVertically,
) {
    Column(Modifier.weight(1f)) {
        Text(title, style = Letters.strong)
        Soft(detail, style = Letters.small)
    }
    // The whole row is the switch.
    Switch(
        isOn, onCheckedChange = null,
        colors = SwitchDefaults.colors(
            checkedTrackColor = theme.lamp, checkedThumbColor = theme.onLamp, checkedBorderColor = theme.lamp,
            uncheckedTrackColor = theme.fill, uncheckedThumbColor = theme.off, uncheckedBorderColor = theme.off,
        ),
    )
}

@Composable
private fun <Value> Choice(
    title: String, detail: String, value: Value, options: List<Pair<Value, String>>, isEnabled: Boolean = true, change: (Value) -> Unit,
) {
    var isOpen by remember { mutableStateOf(false) }
    Box {
        Column(
            Modifier.fillMaxWidth().clickable(isEnabled, role = Role.DropdownList) { isOpen = true }.alpha(if (isEnabled) 1f else 0.5f)
                .heightIn(min = 72.dp).padding(vertical = 12.dp),
            Arrangement.Center,
        ) {
            RowOrColumn(below = 2.dp, grows = { it == 0 }) {
                Text(title, style = Letters.strong)
                Row(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(options.firstOrNull { it.first == value }?.second.orEmpty(), color = theme.action, style = Letters.small.copy(fontWeight = Letters.strong.fontWeight))
                    Sign(Icons.choose, size = 16.dp, color = theme.action)
                }
            }
            Soft(detail, style = Letters.small)
        }
        Box(Modifier.align(Alignment.TopEnd)) {
            DropdownMenu(isOpen, { isOpen = false }, containerColor = theme.sheet) {
                for ((option, name) in options) {
                    DropdownMenuItem(
                        { Text(name, style = Letters.body) },
                        onClick = {
                            isOpen = false
                            change(option)
                        },
                        modifier = Modifier.semantics { selected = option == value },
                        trailingIcon = { if (option == value) Sign(Icons.check, size = 18.dp, color = theme.action) },
                    )
                }
            }
        }
    }
}
