package app

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import kit.PauseLength
import kit.UNTIL_RESUMED
import kit.Wording
import kotlinx.coroutines.launch
import java.io.IOException
import java.time.Instant

/** "Per quanto tempo?" */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PauseChoice(close: () -> Unit) {
    val model = LocalModel.current
    val scope = rememberCoroutineScope()
    val sheet = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    var hasFailed by remember { mutableStateOf(false) }
    val leave: () -> Unit = { scope.launch { sheet.hide() }.invokeOnCompletion { close() } }
    fun pause(length: PauseLength) = try {
        model.startPause(length)
        leave()
    } catch (_: IOException) {
        hasFailed = true
    }
    ModalBottomSheet(close, sheetState = sheet, containerColor = theme.sheet, contentColor = theme.ink, shape = RoundedCornerShape(topStart = 26.dp, topEnd = 26.dp)) {
        Column(
            Modifier.verticalScroll(rememberScrollState()).padding(start = 20.dp, end = 20.dp, bottom = 16.dp), Arrangement.spacedBy(14.dp),
        ) {
            Title(say("Per quanto tempo?", "For how long?"))
            Soft(
                say(
                    "In pausa nessuno vede dove sei, e tu non vedi gli altri. L'ultima posizione viene cancellata dal server.",
                    "While you are paused nobody sees where you are, and you do not see the others. Your last location is deleted from the server.",
                ),
            )
            if (hasFailed) {
                ProblemCard(
                    say(
                        "La pausa non è partita: il telefono non riesce a salvarla. Libera un po' di spazio e riprova.",
                        "The pause has not started: the phone cannot save it. Free up some space and try again.",
                    ),
                )
            }
            val words = Words.at()
            val morning = words.hour(PauseLength.UNTIL_TOMORROW.end(words.now))
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Length(say("Un'ora", "One hour"), words.until(PauseLength.HOUR.end(words.now))) { pause(PauseLength.HOUR) }
                Length(say("Fino a domani", "Until tomorrow"), say("alle $morning", "at $morning")) { pause(PauseLength.UNTIL_TOMORROW) }
                Length(say("Finché non riprendo io", "Until I resume"), say("senza scadenza", "no end")) { pause(PauseLength.UNTIL_RESUMED) }
            }
            BigButton(say("Annulla", "Cancel"), Modifier.fillMaxWidth(), kind = Kind.QUIET, onClick = leave)
        }
    }
}

@Composable
private fun Length(title: String, detail: String, onClick: () -> Unit) = Surface(
    onClick, Modifier.fillMaxWidth(), shape = RoundedCornerShape(18.dp), color = theme.fill, contentColor = theme.ink,
) {
    Row(
        Modifier.heightIn(min = 70.dp).padding(horizontal = 18.dp, vertical = 12.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Text(title, style = Letters.strong)
            Soft(detail, style = Letters.small)
        }
        Sign(Icons.next, color = theme.soft)
    }
}

/** Covers the map for as long as the pause lasts. */
@Composable
fun PausedPanel(maxHeight: Dp, modifier: Modifier, change: () -> Unit) {
    val model = LocalModel.current
    val end = model.sharingStatus.pausedUntil?.takeIf { it != UNTIL_RESUMED }
    Panel(
        maxHeight, modifier,
        buttons = {
            Column(Modifier.padding(top = 22.dp), Arrangement.spacedBy(10.dp)) {
                BigButton(say("Riprendi adesso", "Resume now"), Modifier.fillMaxWidth(), Icons.play, Kind.LAMP) { model.endPause() }
                BigButton(say("Cambia durata", "Change duration"), Modifier.fillMaxWidth(), kind = Kind.QUIET, onClick = change)
            }
        },
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Title(say("In pausa", "Paused") + end?.let { " " + Words.at().until(it) }.orEmpty())
            HiddenStatus(
                listOf(
                    if (theme.isEye) say("Hai messo l'anello: nessuno vede dove sei.", "The ring is on: nobody sees where you are.")
                    else say("Nessuno vede dove sei.", "Nobody sees where you are."),
                    whoKnows(model.people.map { it.name }, model.pausedSince),
                ).filter { it.isNotEmpty() }.joinToString(" "),
            )
            if (end != null) {
                Soft(say("Alla fine la tua posizione riparte da sola.", "At the end your location starts again on its own."))
            }
        }
    }
}

private fun whoKnows(names: List<String>, since: Instant?): String {
    if (names.isEmpty()) return ""
    val from = since?.let { " " + Words.at().from(it) }.orEmpty()
    val who = Wording.list(names, Words.language)
    return if (names.size == 1) say("$who vede solo che sei in pausa$from.", "$who only sees that you have been paused$from.")
    else say("$who vedono solo che sei in pausa$from.", "$who only see that you have been paused$from.")
}

/** Covers the map while Android does not let the app read the position when it is closed. */
@Composable
fun BlockedPanel(maxHeight: Dp, modifier: Modifier) {
    val asker = LocalAsker.current
    Panel(
        maxHeight, modifier,
        buttons = {
            BigButton(
                if (asker.canAskLocation) say("Permetti la posizione", "Allow location") else say("Apri Impostazioni", "Open Settings"),
                Modifier.fillMaxWidth().padding(top = 22.dp), kind = Kind.LAMP,
            ) { asker.fix(kit.Trouble.Remedy.APP_SETTINGS) }
        },
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Title(say("Posizione spenta", "Location off"))
            HiddenStatus(say("Non vedi gli altri e loro non vedono te.", "You cannot see the others and they cannot see you."))
            Text(
                marked(say("Per ricominciare scegli **${asker.always}**.", "To start again choose **${asker.always}**.")), color = theme.soft,
            )
        }
    }
}

/** Never says "nobody sees you" before the server has confirmed it. */
@Composable
private fun HiddenStatus(whenHidden: String) {
    val model = LocalModel.current
    if (!model.sharingStatus.mayStillBeVisible) {
        Soft(whenHidden)
    } else if (model.isTellingServer) {
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            CircularProgressIndicator(Modifier.size(18.dp), color = theme.soft, strokeWidth = 2.dp)
            Soft(say("Avviso il server…", "Telling the server…"))
        }
    } else {
        ProblemCard(
            say(
                "Il server non lo sa ancora: gli altri possono vedere l'ultima posizione inviata. Lanternkin riprova da sola.",
                "The server does not know yet: the others can see the last location you sent. Lanternkin keeps trying on its own.",
            ),
        ) { model.tryAgainNow() }
    }
}

/** What stays in the middle of the map. The Eye theme has a ring for the pause. */
@Composable
fun PauseEmblem(isBlocked: Boolean, modifier: Modifier = Modifier) {
    val theme = theme
    Box(
        modifier.size(128.dp).drawBehind {
            val width = 4.dp.toPx()
            drawCircle(theme.sheet)
            drawCircle(
                theme.off, size.minDimension / 2 - width / 2,
                style = Stroke(width, pathEffect = PathEffect.dashPathEffect(floatArrayOf(9.dp.toPx(), 7.dp.toPx()))),
            )
        },
        Alignment.Center,
    ) { Sign(if (isBlocked) Icons.placeOff else Icons.pause, size = 60.dp, color = theme.ink) }
}
