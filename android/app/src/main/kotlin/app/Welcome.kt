package app

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kit.Demo
import kit.Permissions
import kit.PersonCard
import java.time.Instant

private enum class WelcomeStep { NAME, PERMISSIONS, CODE, SERVER }

/** First launch: name, permissions, and the first code. */
@Composable
fun Welcome() {
    val model = LocalModel.current
    var step by remember { mutableStateOf(WelcomeStep.NAME) }
    // The page that slides away can still be touched.
    val back = { step = WelcomeStep.entries[(step.ordinal - 1).coerceAtLeast(0)] }
    // The identity of before could not be used: the introduction starts again.
    LaunchedEffect(Unit) { model.choices.isWelcomed = false }
    BackHandler(step != WelcomeStep.NAME) { back() }
    AnimatedContent(
        step,
        transitionSpec = {
            val way = if (targetState > initialState) 1 else -1
            slideInHorizontally { it * way } togetherWith slideOutHorizontally { -it * way }
        },
        label = "welcome",
    ) { shown ->
        when (shown) {
            WelcomeStep.NAME -> NameStep { step = WelcomeStep.PERMISSIONS }
            WelcomeStep.PERMISSIONS -> PermissionStep(back) { step = WelcomeStep.CODE }
            WelcomeStep.CODE -> FirstCodeStep(back) { step = WelcomeStep.SERVER }
            WelcomeStep.SERVER -> ServerStep(back)
        }
    }
}

/** For whoever has no code yet, or only wants to look. */
@Composable
private fun DemoButton() {
    val route = LocalRoute.current
    val context = LocalContext.current
    val choices = LocalModel.current.choices
    val focus = LocalFocusManager.current
    BigButton(say("Prova con persone inventate", "Try it with made-up people"), Modifier.fillMaxWidth(), kind = Kind.QUIET) {
        // The keyboard would stay above the map.
        focus.clearFocus()
        route.demo = AppModel(context.applicationContext, choices, Demo(Instant.now()))
    }
}

@Composable
private fun NameStep(next: () -> Unit) {
    val model = LocalModel.current
    val name = model.choices.draftName
    val isValid = PersonCard.cleanName(name) != null
    val focus = remember { FocusRequester() }
    Page(
        say("Come ti chiami?", "What is your name?"), leave = null,
        footer = {
            BigButton(say("Continua", "Continue"), Modifier.fillMaxWidth(), kind = Kind.LAMP, isEnabled = isValid, onClick = next)
            DemoButton()
        },
    ) {
        // The phone was erased here. The server may not know yet.
        when (model.deletion) {
            AppModel.Deletion.NONE -> Unit
            AppModel.Deletion.TRAVELLING -> Note(
                say("Cancello il telefono di prima dal server…", "Deleting the previous phone from the server…"),
            )
            AppModel.Deletion.DONE -> Note(
                say("Il server ha cancellato il telefono di prima e le sue posizioni.", "The server has deleted the previous phone and its locations."),
            )
            AppModel.Deletion.WAITING -> ProblemCard(
                say(
                    "Il server non risponde: conserva ancora l'ultima posizione inviata da questo telefono, e chi ti vedeva può vederla. " +
                        "Lanternkin riprova da sola: non eliminare l'app finché questo messaggio non sparisce.",
                    "The server is not answering: it still has the last location sent by this phone, and whoever could see you can still see " +
                        "it. Lanternkin keeps trying on its own: do not delete the app until this message goes away.",
                ),
            ) { model.tryAgainNow() }
        }
        if (model.startsOver) {
            Note(
                say(
                    "Per il server questo è un telefono nuovo: succede quando si reinstalla Lanternkin o si cambia telefono. " +
                        "Le persone di prima vanno aggiunte di nuovo, con il codice.",
                    "For the server this is a new phone: it happens after reinstalling Lanternkin or changing phone. " +
                        "The people you had must be added again, with the code.",
                ),
            )
        }
        Soft(
            say(
                "Lo vedranno solo le persone con cui condividi la posizione. Il server non lo conosce.",
                "Only the people you share your location with will see it. The server does not know it.",
            ),
        )
        val label = say("Il tuo nome", "Your name")
        BasicTextField(
            name, { model.choices.draftName = it }, Modifier.fillMaxWidth().focusRequester(focus).semantics { contentDescription = label },
            textStyle = Letters.strong.copy(color = theme.ink, fontSize = 20.sp, lineHeight = 26.sp),
            keyboardOptions = KeyboardOptions(KeyboardCapitalization.Words, imeAction = ImeAction.Next),
            keyboardActions = KeyboardActions { if (isValid) next() },
            singleLine = true, cursorBrush = SolidColor(theme.action),
        ) { field ->
            Box(
                Modifier.background(theme.fill, RoundedCornerShape(16.dp)).heightIn(min = 60.dp).padding(horizontal = 18.dp, vertical = 14.dp),
                Alignment.CenterStart,
            ) {
                if (name.isEmpty()) Text(label, Modifier.clearAndSetSemantics {}, color = theme.soft, fontSize = 20.sp)
                field()
            }
        }
    }
    // The keyboard would cover what is said about the deletion.
    LaunchedEffect(Unit) { if (name.isEmpty() && model.deletion == AppModel.Deletion.NONE) focus.requestFocus() }
}

/**
 * Android asks one thing at a time, and gives up after two refusals: this screen says first what
 * each one is for. One button leads through all of them.
 */
@Composable
private fun PermissionStep(back: () -> Unit, next: () -> Unit) {
    val model = LocalModel.current
    val asker = LocalAsker.current
    val permissions = model.permissions
    val isAlways = permissions.location == Permissions.Location.ALWAYS
    var hasAskedBattery by remember { mutableStateOf(false) }
    val ask: (() -> Unit)? = when {
        asker.canAskLocation -> asker::askLocation
        !permissions.isBatteryFree && !hasAskedBattery -> {
            { hasAskedBattery = true; asker.askBattery() }
        }
        model.notifications == AppModel.NotificationAccess.NOT_ASKED -> asker::askNotifications
        else -> null
    }
    Page(
        say("Lascia la luce accesa", "Leave the light on"), back,
        footer = {
            if (ask == null && !(isAlways && permissions.isPrecise)) {
                BigButton(say("Apri Impostazioni", "Open Settings"), Modifier.fillMaxWidth(), kind = Kind.QUIET) { asker.openAppSettings() }
            }
            BigButton(say("Continua", "Continue"), Modifier.fillMaxWidth(), kind = Kind.LAMP) { (ask ?: next)() }
        },
    ) {
        Box(Modifier.fillMaxWidth(), Alignment.Center) {
            Box(Modifier.background(theme.halo.copy(alpha = 0.3f), CircleShape).padding(34.dp)) {
                Lamp(say("Io", "Me"), isLit = true, size = 60.dp)
            }
        }
        Body(
            if (ask == null && isAlways && permissions.isPrecise && permissions.isBatteryFree) {
                say(
                    "Tutto pronto: Lanternkin può aggiornare la tua posizione anche quando è chiusa.",
                    "All set: Lanternkin can update your location even when it is closed.",
                )
            } else {
                say(
                    "Lanternkin aggiorna la tua posizione anche quando è chiusa. Android te lo chiede una cosa alla volta.",
                    "Lanternkin updates your location even when it is closed. Android asks you one thing at a time.",
                )
            },
        )
        Column(verticalArrangement = Arrangement.spacedBy(18.dp)) {
            Need(
                Icons.place, say("Posizione", "Location"), isAlways && permissions.isPrecise,
                when (permissions.location) {
                    Permissions.Location.ALWAYS -> if (permissions.isPrecise) {
                        say("Permessa sempre.", "Allowed all the time.")
                    } else {
                        say(
                            "Permessa sempre, ma solo approssimativa: gli altri ti vedono dentro un'area larga alcuni chilometri. " +
                                "Attiva la posizione esatta in Impostazioni.",
                            "Allowed all the time, but only approximate: the others see you inside an area a few kilometres wide. " +
                                "Turn on precise location in Settings.",
                        )
                    }
                    // The words of the phone, whatever its language is.
                    Permissions.Location.WHILE_USING -> say(
                        "Manca un passo. Nella pagina che si apre scegli **${asker.always}**.",
                        "One more step. On the page that opens choose **${asker.always}**.",
                    )
                    Permissions.Location.NEVER -> if (asker.canAskLocation) {
                        say(
                            "Prima permettila mentre usi l'app, poi sempre. Senza, non vedi gli altri e loro non vedono te.",
                            "Allow it first while using the app, then all the time. Without it you cannot see the others and they cannot see you.",
                        )
                    } else {
                        say(
                            "Senza, non vedi gli altri e loro non vedono te. Per cambiarla apri Impostazioni, Autorizzazioni, Posizione, " +
                                "e scegli **${asker.always}**.",
                            "Without it you cannot see the others and they cannot see you. To change it open Settings, Permissions, Location, " +
                                "and choose **${asker.always}**.",
                        )
                    }
                },
            )
            Need(
                Icons.battery, say("Batteria", "Battery"), permissions.isBatteryFree,
                if (permissions.isBatteryFree) {
                    say("Senza limiti. Il GPS lavora solo quando ti sposti.", "Unrestricted. The GPS works only while you are moving.")
                } else {
                    say(
                        "Senza limiti, o Android ferma Lanternkin dopo qualche ora. Il GPS lavora solo quando ti sposti.",
                        "Without limits, or Android stops Lanternkin after a few hours. The GPS works only while you are moving.",
                    )
                },
            )
            Need(
                Icons.bell, say("Avvisi", "Notifications"), model.notifications == AppModel.NotificationAccess.ALLOWED,
                say(
                    "Una riga silenziosa ti ricorda che la condivisione è attiva. Un avviso ti dice se si ferma.",
                    "A silent line reminds you that sharing is on. An alert tells you if it stops.",
                ),
            )
        }
    }
}

/** One thing that Android has to allow. */
@Composable
private fun Need(icon: ImageVector, title: String, isDone: Boolean, text: String) {
    val state = if (isDone) say("Permesso", "Allowed") else say("Da permettere", "Not allowed yet")
    Row(Modifier.semantics(mergeDescendants = true) { stateDescription = state }, Arrangement.spacedBy(14.dp)) {
        Box(Modifier.size(40.dp).background(theme.fill, RoundedCornerShape(12.dp)), Alignment.Center) { Sign(icon, size = 20.dp) }
        Column(Modifier.weight(1f)) {
            Text(title, fontWeight = FontWeight.SemiBold)
            Text(marked(text), color = theme.soft)
        }
        if (isDone) {
            Box(Modifier.size(26.dp).background(theme.lamp, CircleShape), Alignment.Center) { Sign(Icons.check, size = 16.dp, color = theme.onLamp) }
        } else {
            Box(Modifier.size(26.dp).border(2.dp, theme.off, CircleShape))
        }
    }
}

@Composable
private fun FirstCodeStep(back: () -> Unit, explain: () -> Unit) {
    val route = LocalRoute.current
    Page(
        say("Inquadra il primo codice", "Scan the first code"), back,
        footer = {
            BigButton(say("Inquadra il codice", "Scan the code"), Modifier.fillMaxWidth(), Icons.scan) { route.pairing = PairingStart.SCAN }
            DemoButton()
        },
    ) {
        Body(
            say(
                "Trova una persona che usa già Lanternkin. Sul suo telefono: Impostazioni, Aggiungi una persona.",
                "Find somebody who already uses Lanternkin. On their phone: Settings, Add a person.",
            ),
        )
        Soft(
            say(
                "Se sei la prima persona, il codice te lo dà chi gestisce il server.",
                "If you are the first person, you get the code from whoever runs the server.",
            ),
        )
        Row(
            Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(theme.fill).clickable(role = Role.Button, onClick = explain)
                .heightIn(min = 56.dp).padding(horizontal = 18.dp, vertical = 12.dp),
            Arrangement.spacedBy(12.dp), Alignment.CenterVertically,
        ) {
            Text(say("Non hai ancora un server?", "No server yet?"), Modifier.weight(1f), fontWeight = FontWeight.SemiBold)
            Sign(Icons.next, size = 20.dp, color = theme.soft)
        }
        Soft(
            say(
                "Il codice si legge solo di persona: così solo i vostri telefoni possono leggere le posizioni.",
                "The code is scanned only in person: this way only your phones can read the locations.",
            ),
        )
    }
}

private const val GUIDE = "https://github.com/acascioli/lanternkin/blob/main/GUIDE.md"

/** For whoever finds the app before knowing anybody who uses it. */
@Composable
private fun ServerStep(back: () -> Unit) {
    val links = LocalUriHandler.current
    Page(
        say("Che cosa serve", "What you need"), back,
        footer = {
            BigButton(say("Apri la guida (in inglese)", "Open the guide"), Modifier.fillMaxWidth(), kind = Kind.LAMP) {
                // Without a browser there is nothing to open it with.
                runCatching { links.openUri(GUIDE) }
            }
        },
    ) {
        Body(
            say(
                "Lanternkin non ha un server pubblico: ogni famiglia usa il proprio. Basta che lo installi una persona sola.",
                "Lanternkin has no public server: every family uses its own. One person installs it for everybody.",
            ),
        )
        Step(
            1, say("Il server", "The server"),
            say(
                "Una piccola macchina Debian sempre accesa, con un indirizzo in rete. La guida dice quali comandi dare.",
                "A small Debian machine that is always on, with an address on the internet. The guide has the commands to run.",
            ),
        )
        Step(
            2, say("Le mappe", "The maps"),
            say(
                "Si sceglie di quali zone avere strade ed edifici: una regione, un paese o più di uno.",
                "You choose which areas have streets and buildings: a region, a country, or more than one.",
            ),
        )
        Step(
            3, say("Il primo codice", "The first code"),
            say(
                "Lo crea il server, e lo inquadra il primo telefono. Da lì ogni telefono può aggiungere il successivo.",
                "The server makes it, and the first phone scans it. From then on every phone can add the next one.",
            ),
        )
    }
}

@Composable
private fun Step(number: Int, title: String, text: String) {
    Row(Modifier.semantics(mergeDescendants = true) {}, Arrangement.spacedBy(14.dp)) {
        // Digits as wide as each other, or the texts would not line up.
        Text(
            "$number", Modifier.clearAndSetSemantics {}, color = theme.soft, fontWeight = FontWeight.Bold,
            style = Letters.strong.copy(fontSize = 22.sp, lineHeight = 26.sp, fontFeatureSettings = "tnum"),
        )
        Column(Modifier.weight(1f)) {
            Text(title, fontWeight = FontWeight.SemiBold)
            Text(text, color = theme.soft)
        }
    }
}
