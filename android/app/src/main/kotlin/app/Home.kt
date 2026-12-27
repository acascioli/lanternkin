package app

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.LifecycleStartEffect
import kit.Asking
import kit.Place
import kit.Presence
import kit.Trouble
import kit.code
import message.DeviceId
import java.time.Instant

/** The map, and below it the people, one person, or the pause. */
@Composable
fun Home(isOnScreen: Boolean) {
    val model = LocalModel.current
    val route = LocalRoute.current
    val theme = theme
    var target by remember { mutableStateOf(MapTarget()) }
    val eyes = remember { MapEyes() }
    var panelHeight by remember { mutableIntStateOf(0) }
    var signHeight by remember { mutableIntStateOf(0) }
    var isChoosingPause by remember { mutableStateOf(false) }
    val isHidden = model.isHidden
    val top = WindowInsets.safeDrawing.getTop(LocalDensity.current)
    val eye = with(LocalDensity.current) { top.toDp() } + 60.dp
    val choose = { id: DeviceId -> target = MapTarget(id, target.request + 1) }
    val showEveryone = { target = MapTarget(request = target.request + 1) }

    LifecycleStartEffect(isOnScreen, isHidden) {
        model.tracker.isMapOpen = isOnScreen && !isHidden
        onStopOrDispose { model.tracker.isMapOpen = false }
    }
    LaunchedEffect(isHidden) {
        isChoosingPause = false
        if (isHidden) target = target.copy(person = null)
    }
    // Somebody who is no longer here.
    LaunchedEffect(model.people) { if (target.person?.let(model::row) == null && target.person != null) target = target.copy(person = null) }
    BackHandler(isOnScreen && target.person != null) { target = target.copy(person = null) }

    BoxWithConstraints(Modifier.fillMaxSize().background(theme.land)) {
        val panelLimit = maxHeight * 0.62f
        val pins = if (isHidden) emptyList() else pins(model)
        val server = model.server
        if (server != null) {
            val buttons = with(LocalDensity.current) { (if (theme.isEye) 150.dp else 60.dp).roundToPx() }
            Box(if (isHidden) Modifier.clearAndSetSemantics {} else Modifier) {
                FamilyMap(
                    server, model.mapArea, model.choices.isMapDetailed, pins, target, Covered(top + buttons, panelHeight + signHeight), eyes,
                    model.tracker.compass, choose,
                )
            }
            if (theme.isEye && !isHidden) {
                EyeOverlay(pins, target.person, eyes, DpOffset(maxWidth / 2, eye), model.choices.eyeMoves, isOnScreen, showEveryone)
            }
        }
        if (isHidden) {
            val hasRing = theme.isEye && model.isPaused
            Box(
                // Nothing under this can be touched.
                Modifier.fillMaxSize().background(theme.background.copy(alpha = 0.62f)).clickable(null, null) {}.clearAndSetSemantics {}
                    .padding(top = with(LocalDensity.current) { top.toDp() }, bottom = with(LocalDensity.current) { panelHeight.toDp() }),
                Alignment.Center,
            ) { if (!hasRing) PauseEmblem(isBlocked = !model.isPaused) }
            if (hasRing) RingOverlay(DpOffset(maxWidth / 2, eye), maxHeight - with(LocalDensity.current) { panelHeight.toDp() })
        }
        Column(Modifier.fillMaxSize()) {
            Buttons(
                isOnPerson = target.person != null, canShowAll = !theme.isEye && pins.isNotEmpty(), back = { target = target.copy(person = null) }, showEveryone,
            )
            Spacer(Modifier.weight(1f))
            if (model.isDemo) {
                RowOrColumn(Modifier.padding(end = 12.dp).onSizeChanged { signHeight = it.height }, grows = { it == 0 }, below = 0.dp) {
                    Box(contentAlignment = Alignment.BottomStart) { Credit() }
                    Box(Modifier.padding(start = 12.dp, bottom = 8.dp)) { DemoSign(route.leaveDemo) }
                }
            } else {
                Credit()
            }
            Box(Modifier.onSizeChanged { panelHeight = it.height }) {
                val row = target.person?.let(model::row)
                when {
                    model.isPaused -> PausedPanel(panelLimit, Modifier) { isChoosingPause = true }
                    isHidden && model.people.isNotEmpty() -> BlockedPanel(panelLimit, Modifier)
                    row != null -> PersonPanel(row, panelLimit)
                    model.people.isEmpty() && model.isDemo -> NobodyLeftPanel(panelLimit, route.leaveDemo)
                    model.people.isEmpty() -> NobodyPanel(panelLimit) { route.open(Destination.WATCHERS) }
                    else -> PeoplePanel(panelLimit, choose, pause = { isChoosingPause = true }) { route.open(Destination.WATCHERS) }
                }
            }
        }
    }
    if (isChoosingPause) PauseChoice { isChoosingPause = false }
}

private fun pins(model: AppModel): List<Pin> {
    val people = model.people.mapNotNull { row ->
        val position = row.person.last?.position
        if (row.presence.seen == null || position == null) return@mapNotNull null
        Pin(
            row.id, row.name, row.person.figure, Place.of(position.latE7 / 1e7, position.lonE7 / 1e7), position.accuracyM.toDouble(), row.presence.isLive,
            row.status.sentence,
        )
    }
    val me = model.tracker.myFix?.let {
        val isLit = model.permissions.isLocationOn && !model.tracker.isMyFixOld
        Pin(null, say("Io", "Me"), null, Place.of(it.lat, it.lon), it.accuracyM.toDouble(), isLit, sentence = "")
    }
    return people + listOfNotNull(me)
}

@Composable
private fun Buttons(isOnPerson: Boolean, canShowAll: Boolean, back: () -> Unit, showEveryone: () -> Unit) {
    val model = LocalModel.current
    val route = LocalRoute.current
    val hasTroubles = model.troubles.isNotEmpty()
    Row(
        Modifier.fillMaxWidth().windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Top + WindowInsetsSides.Horizontal))
            .padding(horizontal = 14.dp, vertical = 8.dp),
    ) {
        if (isOnPerson) FloatingButton(say("Torna a tutte le persone", "Back to everybody"), Icons.back, onClick = back)
        Spacer(Modifier.weight(1f))
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            FloatingButton(
                if (hasTroubles) say("Impostazioni, c'è qualcosa da sistemare", "Settings, there is something to fix") else say("Impostazioni", "Settings"),
                Icons.settings, hasDot = hasTroubles,
            ) { route.open(Destination.SETTINGS) }
            if (canShowAll) FloatingButton(say("Mostra tutti sulla mappa", "Show everybody on the map"), Icons.everybody, onClick = showEveryone)
        }
    }
}

@Composable
private fun Credit() {
    val links = LocalUriHandler.current
    Text(
        "© OpenStreetMap",
        Modifier.padding(start = 12.dp, bottom = 8.dp).background(theme.sheet.copy(alpha = 0.88f), RoundedCornerShape(7.dp))
            .clickable(role = Role.Button) {
                try {
                    links.openUri("https://www.openstreetmap.org/copyright")
                } catch (_: IllegalArgumentException) {
                    // There is no browser.
                }
            }.padding(horizontal = 8.dp, vertical = 3.dp),
        color = theme.soft, fontSize = 12.sp, lineHeight = 16.sp,
    )
}

/** Always in sight: nobody must take these people for real ones. */
@Composable
private fun DemoSign(leave: () -> Unit) = Row(
    Modifier.shadow(5.dp, CircleShape).background(theme.float, CircleShape).padding(start = 16.dp),
    Arrangement.spacedBy(10.dp), Alignment.CenterVertically,
) {
    val label = say("Esci dalla prova", "Leave the trial")
    Text(say("Persone inventate", "Made-up people"), Modifier.weight(1f, fill = false), style = Letters.small.copy(fontWeight = FontWeight.SemiBold))
    Box(
        Modifier.background(theme.lamp, CircleShape).clip(CircleShape).clickable(role = Role.Button, onClick = leave)
            .heightIn(min = 48.dp).padding(horizontal = 16.dp).semantics { contentDescription = label },
        Alignment.Center,
    ) {
        Text(say("Esci", "Exit"), Modifier.clearAndSetSemantics {}, color = theme.onLamp, style = Letters.small.copy(fontWeight = FontWeight.Bold))
    }
}

@Composable
private fun NobodyLeftPanel(maxHeight: Dp, leave: () -> Unit) = Panel(
    maxHeight,
    buttons = {
        BigButton(say("Esci dalla prova", "Leave the trial"), Modifier.fillMaxWidth().padding(top = 18.dp), kind = Kind.LAMP, onClick = leave)
    },
) {
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Title(say("Non è rimasto nessuno", "Nobody is left"))
        Soft(
            say(
                "Hai smesso di condividere con tutte le persone inventate. Esci e ricomincia per rivederle.",
                "You stopped sharing with all the made-up people. Leave and start again to see them.",
            ),
        )
    }
}

// Everybody

@Composable
private fun PeoplePanel(maxHeight: Dp, choose: (DeviceId) -> Unit, pause: () -> Unit, watchers: () -> Unit) {
    val model = LocalModel.current
    Panel(
        maxHeight,
        buttons = {
            RowOrColumn(Modifier.padding(top = 12.dp), grows = { it == 0 }) {
                BigButton(watcherCount(model.watcherCount), icon = Icons.eye, kind = Kind.QUIET, onClick = watchers)
                BigButton(say("Pausa", "Pause"), icon = Icons.pause, onClick = pause)
            }
        },
    ) {
        model.stoppedSince?.let { StoppedNotice(it) }
        // Old positions are still shown, with their age. This says why they do not change.
        if (Trouble.SERVER_UNREACHABLE in model.troubles) {
            ProblemCard(
                say("Server non raggiungibile: vedi le ultime posizioni arrivate.", "Server not reachable: you see the last locations that arrived."),
                Modifier.padding(bottom = 4.dp),
            )
        }
        for (row in model.people) {
            PersonLine(row) { choose(row.id) }
            if (row.id != model.people.last().id) Divider()
        }
    }
}

/** Android starts nothing again after somebody stopped the app by hand: the others have been looking at an old position. */
@Composable
private fun StoppedNotice(since: Instant) {
    val model = LocalModel.current
    ProblemCard(
        marked(
            say(
                "La condivisione era ferma ${Words.at().from(since)}, perché qualcuno ha arrestato Lanternkin dalle impostazioni del telefono. " +
                    "Adesso è ripartita.",
                "Sharing had been stopped ${Words.at().from(since)}, because somebody force-stopped Lanternkin in the settings of the phone. " +
                    "It is on again now.",
            ),
        ),
        Modifier.padding(bottom = 6.dp), say("Ho capito", "Got it"), model::forgetStop,
    )
}

private fun watcherCount(count: Int) = when (count) {
    0 -> say("Non mi vede nessuno", "Nobody sees me")
    1 -> say("Mi vede 1 persona", "1 person sees me")
    else -> say("Mi vedono in $count", "$count people see me")
}

@Composable
private fun NobodyPanel(maxHeight: Dp, watchers: () -> Unit) {
    val route = LocalRoute.current
    val count = LocalModel.current.watcherCount
    Panel(
        maxHeight,
        buttons = {
            Column(Modifier.padding(top = 18.dp), Arrangement.spacedBy(10.dp)) {
                BigButton(say("Aggiungi una persona", "Add a person"), Modifier.fillMaxWidth(), Icons.addPerson, Kind.LAMP) {
                    route.pairing = PairingStart.MY_CODE
                }
                // Removed a moment ago, and the server does not know it yet.
                if (count > 0) BigButton(watcherCount(count), Modifier.fillMaxWidth(), Icons.eye, Kind.QUIET, onClick = watchers)
            }
        },
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Title(say("Ancora nessuno", "Nobody yet"))
            Soft(
                say(
                    "Aggiungi la prima persona: vi vedrete a vicenda appena avrete inquadrato i vostri codici.",
                    "Add the first person: you will see each other as soon as you have scanned each other's code.",
                ),
            )
        }
    }
}

@Composable
private fun PersonLine(row: PersonRow, onClick: () -> Unit) = Row(
    Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = onClick).heightIn(min = 66.dp).padding(vertical = 10.dp),
    Arrangement.spacedBy(14.dp), Alignment.CenterVertically,
) {
    val isLive = row.presence.isLive
    Portrait(row.name, row.person.figure, isLive)
    RowOrColumn(Modifier.weight(1f), below = 2.dp, grows = { it == 0 }) {
        Column {
            Text(row.name, style = if (theme.isEye) theme.title(20.sp) else Letters.strong)
            Soft(
                if (row.needsUpdate) say("Aggiorna Lanternkin per vedere dov'è", "Update Lanternkin to see where they are") else row.status.title,
                style = Letters.small,
            )
        }
        if (row.status.time.isNotEmpty()) {
            Text(
                row.status.time, color = if (isLive) theme.ink else theme.soft, textAlign = if (isTextHuge) TextAlign.Start else TextAlign.End,
                style = if (isLive) Letters.small.copy(fontWeight = FontWeight.SemiBold) else Letters.small,
            )
        }
    }
}

// One person

@Composable
private fun PersonPanel(row: PersonRow, maxHeight: Dp) {
    val model = LocalModel.current
    val route = LocalRoute.current
    val context = LocalContext.current
    val canBeAsked = model.canAsk && row.presence.canBeAsked
    val place = row.person.last?.position?.takeIf { row.presence.seen != null && !row.needsUpdate }
    val mustShowCode = row.presence == Presence.NotAgreed && !row.needsUpdate
    var isChoosingApp by remember { mutableStateOf(false) }
    LaunchedEffect(place == null) { if (place == null) isChoosingApp = false }
    Panel(
        maxHeight,
        buttons = {
            if (mustShowCode) {
                BigButton(say("Mostra il tuo codice", "Show your code"), Modifier.fillMaxWidth().padding(top = 14.dp), Icons.code, Kind.LAMP) {
                    route.pairing = PairingStart.MY_CODE
                }
            } else if (canBeAsked || place != null) {
                RowOrColumn(Modifier.padding(top = 14.dp)) {
                    if (canBeAsked) AskButton(row)
                    if (place != null) {
                        BigButton(say("Indicazioni", "Directions"), icon = Icons.go) {
                            val app = context.navigatorFor(model.choices.navigator)
                            if (app == null) isChoosingApp = true else context.go(app, place.latE7, place.lonE7)
                        }
                    }
                }
            }
        },
    ) {
        Row(Modifier.padding(vertical = 9.dp), Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
            Portrait(row.name, row.person.figure, row.presence.isLive, 52.dp)
            Column(Modifier.weight(1f)) {
                Title(row.name)
                Soft(row.status.sentence)
            }
        }
        for (fact in row.status.facts) FactRow(fact.label, fact.value)
        FactRow(say("Codice del telefono", "Phone code"), row.id.code)
        if (canBeAsked) AskNote(row)
        if (row.needsUpdate) {
            Body(
                say(
                    "Il telefono di ${row.name} usa una versione più recente. Aggiorna Lanternkin per vedere dov'è.",
                    "${row.name}'s phone uses a newer version. Update Lanternkin to see where they are.",
                ),
                Modifier.padding(top = 14.dp),
            )
        } else if (mustShowCode) {
            Body(
                say(
                    "Fai inquadrare il tuo codice sul telefono di ${row.name}: finché non succede non vi vedete.",
                    "Have ${row.name}'s phone scan your code: until then you cannot see each other.",
                ),
                Modifier.padding(top = 14.dp),
            )
        }
    }
    if (isChoosingApp && place != null) {
        NavigatorQuestion({ isChoosingApp = false }) { context.go(it, place.latE7, place.lonE7) }
    }
}

// Asking

@Composable
private fun AskButton(row: PersonRow) {
    val model = LocalModel.current
    val step = model.asks[row.id]?.step(now()) ?: Asking.Step.Ready
    val isAlert = step is Asking.Step.Unanswered
    BigButton(
        if (isAlert) say("Avvisa", "Send alert") else say("Aggiorna", "Refresh"), icon = if (isAlert) Icons.bell else Icons.refresh, kind = Kind.QUIET,
        isEnabled = isAlert || step == Asking.Step.Ready,
        label = if (isAlert) say("Manda un avviso a ${row.name}", "Send an alert to ${row.name}") else null,
    ) { model.ask(row.id, isAlert) }
}

/** Changes on its own as the time passes, and is read aloud when it does. */
@Composable
private fun AskNote(row: PersonRow) {
    val asking = LocalModel.current.asks[row.id]
    val place = remember { BringIntoViewRequester() }
    val text = asking?.text(row.name, now())
    // With very large text the answer to the button would stay below, out of sight.
    LaunchedEffect(asking) { if (text != null) place.bringIntoView() }
    if (text != null) {
        Soft(
            text, Modifier.bringIntoViewRequester(place).padding(top = 12.dp).semantics { liveRegion = LiveRegionMode.Polite }, Letters.small,
        )
    }
}

/** What was asked and when, never that an answer will come. */
private fun Asking.text(name: String, now: Instant): String? {
    val words = Words.at(now)
    val state = when (val step = step(now)) {
        Asking.Step.Ready, Asking.Step.Travelling -> null
        is Asking.Step.Waiting -> say("Posizione chiesta ${words.at(step.since)}.", "Location asked ${words.at(step.since)}.")
        is Asking.Step.Unanswered -> say(
            "Chiesta ${words.at(step.since)}, nessuna risposta. Il suo telefono può averla rimandata, oppure lì Lanternkin è chiusa.",
            "Asked ${words.at(step.since)}, no answer. Their phone may have put it off, or Lanternkin is closed there.",
        )
        is Asking.Step.Alerted -> say(
            "Avviso mandato ${words.at(step.at)}. La posizione si aggiorna quando $name apre Lanternkin.",
            "Alert sent ${words.at(step.at)}. The location updates when $name opens Lanternkin.",
        )
        is Asking.Step.Answered -> say(
            "Ha già risposto da poco. Potrai chiedere di nuovo ${words.at(step.until)}.",
            "Already answered a short while ago. You can ask again ${words.at(step.until)}.",
        )
    }
    val trouble = when (problem) {
        null -> null
        Asking.Problem.UNAVAILABLE -> say(
            "A questo telefono non si può ancora chiedere la posizione: la manda da solo quando si sposta.",
            "This phone cannot be asked for its location yet: it sends it on its own when it moves.",
        )
        Asking.Problem.ALERTS_OFF -> say(
            "Non si può mandare un avviso a questo telefono. Forse gli avvisi sono spenti.",
            "An alert cannot be sent to this phone. Its notifications may be off.",
        )
        Asking.Problem.FAILED -> say("La richiesta non è partita. Riprova fra poco.", "The request did not leave. Try again shortly.")
    }
    return listOfNotNull(state, trouble).joinToString(" ").ifEmpty { null }
}
