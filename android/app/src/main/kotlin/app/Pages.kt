package app

import android.content.Context
import android.content.Intent
import android.location.LocationManager
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import engine.EngineState
import engine.SendReason
import kit.Figure
import kit.PairingProblem
import kit.Permissions
import kit.Trouble
import kit.Wording
import kit.code
import java.io.File
import java.io.IOException
import java.time.Instant
import java.time.ZoneId

// Status

fun thingsToFix(count: Int): String {
    val number = Wording.count(count, Words.language).replaceFirstChar { it.uppercase(Words.locale) }
    return when (count) {
        0 -> say("Tutto a posto", "All good")
        1 -> say("Una cosa da sistemare", "One thing to fix")
        else -> say("$number cose da sistemare", "$number things to fix")
    }
}

/** Everything needed to understand whether the phone is doing its job. */
@Composable
fun StatusPage() {
    val model = LocalModel.current
    val route = LocalRoute.current
    val asker = LocalAsker.current
    val context = LocalContext.current
    val troubles = model.troubles
    val sharing = model.sharingStatus
    Page(
        thingsToFix(troubles.size), route::back, leaveLabel = say("Torna alle impostazioni", "Back to the settings"),
        footer = {
            BigButton(say("Registro delle ultime 72 ore", "Log of the last 72 hours"), Modifier.fillMaxWidth(), kind = Kind.QUIET) {
                context.share(model.tracker.journal.export())
            }
            // Under the button it would take half of the screen.
            if (!isTextHuge) JournalNote()
        },
    ) {
        for (trouble in troubles) {
            val remedy = trouble.remedy
            ProblemCard(
                marked("**${trouble.title}** ${trouble.detail}"),
                action = when (remedy) {
                    null -> null
                    Trouble.Remedy.INVITE -> say("Inquadra un codice", "Scan a code")
                    Trouble.Remedy.BATTERY -> say("Togli il limite", "Remove the limit")
                    Trouble.Remedy.APP_SETTINGS ->
                        if (asker.canAskLocation) say("Permetti la posizione", "Allow location") else say("Apri Impostazioni", "Open Settings")
                    Trouble.Remedy.LOCATION_SETTINGS -> say("Apri Impostazioni", "Open Settings")
                },
            ) {
                if (remedy == Trouble.Remedy.INVITE) route.pairing = PairingStart.SCAN else remedy?.let(asker::fix)
            }
        }
        // Read again at every round of the model.
        val hasNetworkLocation = remember(model.permissions, model.people) { context.hasNetworkLocation() }
        Column {
            FactRow(say("Ultimo invio", "Last sent"), sharing.lastSentAt?.let(::whenSent) ?: say("Nessuno", "None"))
            sharing.lastReason?.let { FactRow(say("Motivo", "Reason"), it.text) }
            FactRow(say("In questo momento", "Right now"), model.tracker.state.text)
            FactRow(say("Permesso di posizione", "Location permission"), model.permissions.location.text)
            FactRow(
                say("Come trova la posizione", "How it finds the location"),
                if (hasNetworkLocation) say("GPS e rete", "GPS and network") else say("Solo GPS", "GPS only"),
            )
            FactRow(
                say("Batteria", "Battery"),
                if (model.permissions.isBatteryFree) say("Senza limiti", "Unrestricted") else say("Con limiti", "Restricted"),
            )
            FactRow(
                "Server",
                if (Trouble.SERVER_UNREACHABLE in troubles) say("Non raggiungibile", "Not reachable") else say("Raggiungibile", "Reachable"),
            )
            FactRow(say("Avvisi", "Notifications"), model.notifications.text)
            FactRow(say("Codice di questo telefono", "Code of this phone"), model.myCode)
        }
        if (!hasNetworkLocation) {
            Soft(
                say(
                    "Al chiuso il GPS può non bastare. Se il telefono ha una posizione di rete, si accende nelle sue impostazioni, alla " +
                        "voce Posizione.",
                    "Indoors the GPS may not be enough. If the phone has a network location, you can turn it on in its settings, under Location.",
                ),
                style = Letters.note,
            )
        }
        if (model.notifications == AppModel.NotificationAccess.REFUSED) {
            Soft(
                say(
                    "Con gli avvisi spenti Lanternkin funziona, ma non può dirti se la condivisione si ferma.",
                    "With notifications off Lanternkin works, but cannot tell you if sharing stops.",
                ),
                style = Letters.note,
            )
        }
        if (isTextHuge) JournalNote()
    }
}

@Composable
private fun JournalNote() = Soft(
    say(
        "Nel registro ci sono orari, cause e precisione. Nessuna posizione e nessun nome.",
        "The log has times, causes and accuracy. No locations and no names.",
    ),
    style = Letters.note,
)

private fun whenSent(date: Instant): String {
    val words = Words.at()
    val zone = ZoneId.systemDefault()
    return if (date.atZone(zone).toLocalDate() == words.now.atZone(zone).toLocalDate()) words.hour(date) else words.at(date)
}

private fun Context.hasNetworkLocation(): Boolean {
    val manager = getSystemService(LocationManager::class.java)
    return LocationManager.NETWORK_PROVIDER in manager.allProviders && manager.isProviderEnabled(LocationManager.NETWORK_PROVIDER)
}

fun sharedLog(context: Context) = File(context.cacheDir, "log/lanternkin.jsonl")

/** Only a copy, and only of this file, can be read by the app that is chosen. */
private fun Context.share(journal: File) {
    val copy = sharedLog(this)
    try {
        copy.parentFile?.mkdirs()
        if (journal.exists()) journal.copyTo(copy, overwrite = true) else copy.writeText("")
    } catch (_: IOException) {
        return
    }
    val link = FileProvider.getUriForFile(this, "$packageName.log", copy)
    val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_STREAM, link).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    startActivity(Intent.createChooser(send, null))
}

private val SendReason.text
    get() = when (this) {
        SendReason.START -> say("Avvio", "Start")
        SendReason.DEPARTURE -> say("Partenza", "Departure")
        SendReason.MOVING -> say("Spostamento", "On the move")
        SendReason.ARRIVAL -> say("Arrivo", "Arrival")
        SendReason.HOURLY -> say("Segnale periodico", "Periodic signal")
    }

private val EngineState.text
    get() = when (this) {
        EngineState.STILL -> say("In sosta", "Not moving")
        EngineState.MOVING -> say("In movimento", "Moving")
        EngineState.PAUSED -> say("In pausa", "Paused")
        EngineState.BLOCKED -> say("Posizione spenta", "Location off")
    }

private val Permissions.Location.text
    get() = when (this) {
        Permissions.Location.NEVER -> say("Mai", "Never")
        Permissions.Location.WHILE_USING -> say("Mentre usi l'app", "While using the app")
        Permissions.Location.ALWAYS -> say("Sempre", "Always")
    }

// Who sees me

@Composable
fun WatchersPage() {
    val model = LocalModel.current
    val route = LocalRoute.current
    var leaving by remember { mutableStateOf<PersonRow?>(null) }
    var hasFailed by remember { mutableStateOf(false) }
    val count = model.watcherCount
    val number = Wording.count(count, Words.language)
    Page(
        when {
            model.isHidden && !model.sharingStatus.mayStillBeVisible -> say("Adesso non ti vede nessuno", "Nobody sees you now")
            count == 0 -> say("Non ti vede nessuno", "Nobody sees you")
            count == 1 -> say("Ti vede una persona", "One person sees you")
            else -> say("Ti vedono $number persone", "${number.replaceFirstChar { it.uppercase(Words.locale) }} people see you")
        },
        route::back,
        footer = {
            if (!model.isDemo) {
                BigButton(say("Aggiungi una persona", "Add a person"), Modifier.fillMaxWidth(), Icons.addPerson) { route.pairing = PairingStart.MY_CODE }
            }
        },
    ) {
        if (hasFailed) NothingChanged()
        if (model.hasGoodbyes) {
            ProblemCard("${Trouble.GOODBYE_PENDING.title} ${Trouble.GOODBYE_PENDING.detail}") { model.tryAgainNow() }
        }
        Column {
            for (row in model.people) {
                RowOrColumn(Modifier.padding(vertical = 14.dp), grows = { it == 0 }) {
                    Row(Modifier.semantics(mergeDescendants = true) {}, Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
                        Portrait(row.name, row.person.figure, isLit = row.person.status != null)
                        Column {
                            Text(row.name, style = Letters.strong)
                            Soft(if (row.person.status == null) row.status.title else Words.at().from(row.person.since), style = Letters.small)
                        }
                    }
                    SmallButton(
                        say("Smetti", "Stop"), say("Smetti di condividere con ${row.name}", "Stop sharing with ${row.name}"), theme.danger,
                    ) { leaving = row }
                }
                Divider()
            }
        }
        Soft(
            say(
                "Se smetti con una persona, non vi vedete più a vicenda. Per ricominciare serve di nuovo il codice, di persona.",
                "If you stop with somebody, neither of you sees the other any more. To start again you need the code once more, in person.",
            ),
        )
    }
    leaving?.let { row ->
        Question(
            say("Smettere di condividere con ${row.name}?", "Stop sharing with ${row.name}?"),
            say("Tu e ${row.name} non vi vedrete più.", "You and ${row.name} will no longer see each other."), say("Smetti", "Stop"),
            onYes = {
                leaving = null
                hasFailed = try {
                    model.stopSharing(row.id)
                    false
                } catch (_: PairingProblem) {
                    true
                }
            },
            onNo = { leaving = null },
        )
    }
}

@Composable
private fun NothingChanged() = ProblemCard(
    say(
        "Non è cambiato niente: il telefono non riesce a salvare. Libera un po' di spazio e riprova.",
        "Nothing has changed: the phone cannot save. Free up some space and try again.",
    ),
)

// My figure

/** Where one chooses how the others see them. */
@Composable
fun FigurePage() {
    val model = LocalModel.current
    val route = LocalRoute.current
    var hasFailed by remember { mutableStateOf(false) }
    val choose: (Figure?) -> Unit = {
        hasFailed = try {
            model.choose(it)
            false
        } catch (_: IOException) {
            true
        }
    }
    Page(say("Il tuo personaggio", "Your character"), route::back, leaveLabel = say("Torna alle impostazioni", "Back to the settings")) {
        Body(
            say(
                "Così ti vedono gli altri, sulla mappa e nell'elenco. La scelta viaggia cifrata con la tua posizione: il server non la conosce.",
                "This is how the others see you, on the map and in the list. Your choice travels encrypted with your location: the server " +
                    "does not know it.",
            ),
        )
        if (hasFailed) NothingChanged()
        // Three in a row. With very large text one, with the name beside it.
        val options = listOf<Figure?>(null) + Figure.entries
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            for (line in options.chunked(if (isTextHuge) 1 else 3)) {
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    for (figure in line) Option(figure, isChosen = figure == model.myFigure, Modifier.weight(1f)) { choose(figure) }
                    if (!isTextHuge) repeat(3 - line.size) { Box(Modifier.weight(1f)) }
                }
            }
        }
        Soft(
            say(
                "Chi usa una versione precedente di Lanternkin continua a vedere la tua iniziale.",
                "Whoever uses an earlier version of Lanternkin still sees your initial.",
            ),
            style = Letters.note,
        )
    }
}

@Composable
private fun Option(figure: Figure?, isChosen: Boolean, modifier: Modifier, onClick: () -> Unit) {
    val model = LocalModel.current
    val shape = RoundedCornerShape(18.dp)
    val title = figure?.title ?: say("Iniziale", "Initial")
    val picture = @Composable {
        Box(Modifier.size(84.dp, 90.dp), Alignment.Center) {
            if (figure == null) Lamp(model.myName.initial, isLit = true, size = 60.dp) else Miniature(figure, isLit = true, 80.dp)
        }
    }
    Box(
        modifier.clip(shape).then(if (isChosen) Modifier.background(theme.fill).border(2.dp, theme.action, shape) else Modifier)
            .selectable(isChosen, role = Role.RadioButton, onClick = onClick).padding(horizontal = 4.dp, vertical = 10.dp),
    ) {
        if (isTextHuge) {
            Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
                picture()
                Text(title, style = Letters.strong)
            }
        } else {
            Column(Modifier.fillMaxWidth(), Arrangement.spacedBy(6.dp), Alignment.CenterHorizontally) {
                picture()
                Text(title, Modifier.heightIn(min = 40.dp), style = Letters.small.copy(fontWeight = Letters.strong.fontWeight), textAlign = TextAlign.Center)
            }
        }
        if (isChosen) {
            Box(Modifier.align(Alignment.TopEnd).padding(end = 3.dp).size(22.dp).background(theme.action, CircleShape), Alignment.Center) {
                Sign(Icons.check, size = 14.dp, color = theme.background)
            }
        }
    }
}

// Licences

/** The licences of the software of others inside the app. They ask to be shown, in their own words. */
@Composable
fun LicensesPage() {
    val route = LocalRoute.current
    val context = LocalContext.current
    val parts = remember { context.assets.open("licenses.txt").bufferedReader().use { it.readText() }.split("\n==========\n") }
    Page(say("Licenze", "Licenses"), route::back, leaveLabel = say("Torna alle impostazioni", "Back to the settings")) {
        Body(
            say(
                "Lanternkin è un programma libero, con licenza Apache 2.0. Contiene il lavoro di altri, con queste licenze.",
                "Lanternkin is free software under the Apache License 2.0. It contains the work of others, under these licenses.",
            ),
        )
        for (part in parts) Soft(part.trim(), style = Letters.note)
    }
}
