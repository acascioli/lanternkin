package app

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.google.zxing.EncodeHintType
import com.google.zxing.qrcode.decoder.ErrorCorrectionLevel
import com.google.zxing.qrcode.encoder.ByteMatrix
import com.google.zxing.qrcode.encoder.Encoder
import kit.Pairing
import kit.PairingError
import kit.PairingProblem
import kit.Person
import kit.PersonCard
import kit.Scanned
import kit.ServerError
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.time.Duration
import java.time.Instant
import kotlin.time.Duration.Companion.seconds

enum class PairingStart { MY_CODE, SCAN }

private sealed interface PairingStep {
    data object MyCode : PairingStep

    /** I have agreed, and they still have to read my code. */
    data class TheirTurn(val card: PersonCard) : PairingStep
    data object Scan : PairingStep
    data class Confirm(val card: PersonCard, val isKnown: Boolean, val sameName: Person?) : PairingStep
    data class Done(val card: PersonCard) : PairingStep
}

/** Adds somebody: I show my code, I read theirs, and only then I decide. */
@Composable
fun PairingFlow(start: PairingStart, name: String, close: () -> Unit) {
    val model = LocalModel.current
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    var step by remember { mutableStateOf(if (start == PairingStart.MY_CODE) PairingStep.MyCode else PairingStep.Scan) }
    BackHandler(onBack = close)
    AnimatedContent(step, contentKey = { it::class }, label = "pairing") { shown ->
        when (shown) {
            PairingStep.MyCode -> MyCodePage(theirName = null, action = { step = PairingStep.Scan }, close)
            is PairingStep.TheirTurn -> {
                MyCodePage(shown.card.name, action = close, close)
                LaunchedEffect(shown.card) {
                    // Only while somebody is looking.
                    lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
                        while (!model.hasAgreed(shown.card.contact.id)) delay(3.seconds)
                        step = PairingStep.Done(shown.card)
                    }
                }
            }
            PairingStep.Scan -> ScanPage(name, close) { found ->
                when (found) {
                    Scanned.Registered -> close()
                    is Scanned.Someone -> step = PairingStep.Confirm(found.card, found.isKnown, found.sameName)
                }
            }
            is PairingStep.Confirm -> ConfirmPage(shown, close) { isActive ->
                step = if (isActive) PairingStep.Done(shown.card) else PairingStep.TheirTurn(shown.card)
            }
            is PairingStep.Done -> DonePage(shown.card, close)
        }
    }
}

// My code

/** [theirName] is null before reading their code. */
@Composable
private fun MyCodePage(theirName: String?, action: () -> Unit, close: () -> Unit) {
    val model = LocalModel.current
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    var code by remember { mutableStateOf<String?>(null) }
    var expires by remember { mutableStateOf(Instant.MIN) }
    var problem by remember { mutableStateOf<PairingProblem?>(null) }
    var attempt by remember { mutableIntStateOf(0) }
    // An expired code is replaced on its own, also when it expired while nobody was looking.
    LaunchedEffect(attempt) {
        problem = null
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            try {
                while (true) {
                    val asked = Instant.now()
                    val renewal = asked.plusSeconds(20)
                    if (renewal < expires) {
                        delay(Duration.between(renewal, expires).toMillis())
                        continue
                    }
                    code = null
                    code = model.pairing.myCode().text
                    expires = asked + Pairing.INVITE_LIFE
                }
            } catch (e: PairingProblem) {
                code = null
                problem = e
            }
        }
    }
    Page(
        if (theirName == null) say("Fai inquadrare questo codice", "Let them scan this code")
        else say("Ora $theirName inquadra il tuo codice", "Now $theirName scans your code"),
        close, Icons.close, say("Chiudi", "Close"),
        footer = {
            if (theirName == null) {
                BigButton(say("Inquadra l'altro codice", "Scan the other code"), Modifier.fillMaxWidth(), Icons.scan, onClick = action)
            } else {
                BigButton(say("Lo farà più tardi", "They will do it later"), Modifier.fillMaxWidth(), kind = Kind.QUIET, onClick = action)
            }
        },
    ) {
        problem?.let {
            ProblemCard(it.explanation) { attempt++ }
            return@Page
        }
        Box(Modifier.fillMaxWidth(), Alignment.Center) {
            Box(
                Modifier.widthIn(max = 320.dp).background(theme.lamp, RoundedCornerShape(30.dp)).padding(24.dp)
                    .background(Color.White, RoundedCornerShape(14.dp)).padding(16.dp).fillMaxWidth().aspectRatio(1f),
                Alignment.Center,
            ) {
                val shown = code
                if (shown == null) CircularProgressIndicator(color = Theme.DAY.ink) else CodePicture(shown)
            }
        }
        val intro = if (theirName == null) {
            say("Aprite Lanternkin su tutti e due i telefoni, uno accanto all'altro.", "Open Lanternkin on both phones, side by side.")
        } else {
            say(
                "Sull'altro telefono: Impostazioni, Aggiungi una persona, Inquadra l'altro codice.",
                "On the other phone: Settings, Add a person, Scan the other code.",
            )
        }
        Body(if (code == null) intro else intro + " " + life(expires))
        Soft(
            if (theirName == null) {
                say(
                    "Poi inquadri tu il codice dell'altra persona. Così solo i vostri telefoni possono leggere le posizioni.",
                    "Then you scan the other person's code. This way only your two phones can read the locations.",
                )
            } else {
                say(
                    "Finché non lo fa non vi vedete. Appena ha finito te lo dico qui.",
                    "Until then you cannot see each other. You will be told here when it is done.",
                )
            },
        )
    }
}

@Composable
private fun life(expires: Instant): String {
    val minutes = (Duration.between(now(10_000), expires).seconds + 59) / 60
    return if (minutes <= 1) say("Il codice vale ancora un minuto.", "The code is valid for one more minute.")
    else say("Il codice vale ancora $minutes minuti.", "The code is valid for $minutes more minutes.")
}

/** Always black on white: some cameras do not read the opposite. */
@Composable
private fun CodePicture(text: String) {
    val squares = remember(text) { squares(text) }
    val label = say("Il tuo codice, da far inquadrare all'altro telefono", "Your code, to be scanned by the other phone")
    Canvas(Modifier.fillMaxSize().semantics { contentDescription = label }) {
        // Whole pixels, or thin white lines appear between the squares.
        val side = (size.minDimension / squares.width).toInt().coerceAtLeast(1).toFloat()
        val margin = (size.minDimension - side * squares.width) / 2
        for (y in 0 until squares.height) {
            for (x in 0 until squares.width) {
                if (squares[x, y].toInt() == 1) drawRect(Color.Black, Offset(margin + x * side, margin + y * side), Size(side, side))
            }
        }
    }
}

private fun squares(text: String): ByteMatrix =
    Encoder.encode(text, ErrorCorrectionLevel.M, mapOf(EncodeHintType.CHARACTER_SET to "UTF-8")).matrix

// Decision

@Composable
private fun ConfirmPage(step: PairingStep.Confirm, close: () -> Unit, agreed: (isActive: Boolean) -> Unit) {
    val model = LocalModel.current
    val scope = rememberCoroutineScope()
    val name = step.card.name
    var isWorking by remember { mutableStateOf(false) }
    var problem by remember { mutableStateOf<PairingProblem?>(null) }
    fun confirm(replacing: Person? = null) {
        if (isWorking) return
        isWorking = true
        problem = null
        scope.launch {
            try {
                agreed(model.confirm(step.card, replacing?.id))
            } catch (e: PairingProblem) {
                problem = e
            } finally {
                isWorking = false
            }
        }
    }
    // Leaving now would not stop it.
    BackHandler(isWorking) {}
    Page(
        say("Vuoi condividere con $name?", "Share with $name?"), { if (!isWorking) close() }, Icons.close, say("Annulla", "Cancel"),
        footer = {
            problem?.let { ProblemCard(it.explanation) }
            if (isWorking) {
                Box(Modifier.fillMaxWidth(), Alignment.Center) { CircularProgressIndicator(color = theme.action) }
            } else if (step.sameName != null) {
                BigButton(say("È il suo telefono nuovo", "It is their new phone"), Modifier.fillMaxWidth(), kind = Kind.LAMP) { confirm(step.sameName) }
                BigButton(say("È un'altra persona", "It is somebody else"), Modifier.fillMaxWidth(), kind = Kind.QUIET) { confirm() }
            } else {
                BigButton(say("Condividi con $name", "Share with $name"), Modifier.fillMaxWidth(), kind = Kind.LAMP) { confirm() }
            }
        },
    ) {
        TwoLamps(name)
        step.sameName?.card?.name?.let {
            Note(
                say(
                    "Conosci già $it su un altro telefono. Se questo è il suo telefono nuovo, il vecchio smetterà di vederti.",
                    "You already know $it on another phone. If this is their new phone, the old one will stop seeing you.",
                ),
            )
        }
        if (step.isKnown) {
            Body(say("Vi conoscete già: conferma per riprendere a condividere.", "You already know each other: confirm to share again."))
        }
        Line(
            Icons.eye,
            say(
                "$name vedrà la tua posizione, quando risale e la batteria. Tu vedrai le sue.",
                "$name will see your location, how old it is and your battery. You will see theirs.",
            ),
        )
        Line(
            Icons.pause,
            say(
                "Puoi metterti in pausa quando vuoi. $name vedrà che sei in pausa, non il motivo.",
                "You can pause whenever you like. $name will see that you are paused, not why.",
            ),
        )
        Line(Icons.close, say("Ognuno dei due può smettere da solo, in qualsiasi momento.", "Either of you can stop alone, at any time."))
        Line(
            Icons.server,
            say(
                "Chi gestisce il server non può leggere la tua posizione. Può capire quando ti sposti e, se registrasse le richieste " +
                    "delle mappe, in che zona.",
                "Whoever runs the server cannot read your location. They can tell when you move and, if they recorded the map requests, " +
                    "in which area.",
            ),
        )
    }
}

@Composable
private fun Line(icon: ImageVector, text: String) = Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
    Box(Modifier.size(40.dp).background(theme.fill, RoundedCornerShape(12.dp)), Alignment.Center) { Sign(icon, size = 20.dp) }
    Body(text, Modifier.padding(top = 2.dp))
}

@Composable
private fun DonePage(card: PersonCard, close: () -> Unit) {
    val route = LocalRoute.current
    val model = LocalModel.current
    Page(
        if (model.isHidden) say("Tu e ${card.name} siete d'accordo", "You and ${card.name} have agreed")
        else say("Tu e ${card.name} vi vedete", "You and ${card.name} see each other"),
        close, Icons.close, say("Chiudi", "Close"),
        footer = {
            BigButton(say("Vai alla mappa", "Go to the map"), Modifier.fillMaxWidth(), kind = Kind.LAMP) {
                // The settings may be underneath.
                route.backToMap()
                close()
            }
        },
    ) {
        TwoLamps(card.name)
        Body(
            when {
                model.isPaused -> say(
                    "Adesso sei in pausa: vi vedrete quando riprendi.", "You are paused now: you will see each other when you resume.",
                )
                model.isHidden -> say(
                    "Adesso la tua posizione è spenta: vi vedrete quando la permetterai sempre, nelle impostazioni del telefono.",
                    "Your location is off now: you will see each other when you allow it all the time, in the settings of the phone.",
                )
                else -> say(
                    "La sua posizione compare sulla mappa appena il suo telefono la invia.",
                    "Their location appears on the map as soon as their phone sends it.",
                )
            },
        )
    }
}

val PairingProblem.explanation: String
    get() = when (this) {
        is PairingProblem.Code -> when (error) {
            PairingError.NOT_OURS -> say("Questo non è un codice di Lanternkin.", "This is not a Lanternkin code.")
            PairingError.NEWER_VERSION -> say(
                "Questo codice viene da una versione più recente. Aggiorna Lanternkin e riprova.",
                "This code comes from a newer version. Update Lanternkin and try again.",
            )
            PairingError.DAMAGED -> say(
                "Il codice non si legge bene. Riprova più da vicino, o fai creare un codice nuovo.",
                "The code cannot be read well. Try again from closer, or have a new one made.",
            )
        }
        PairingProblem.OwnCode -> say(
            "Questo è il tuo codice. Inquadra quello sull'altro telefono.", "This is your own code. Scan the one on the other phone.",
        )
        PairingProblem.OtherServer -> say(
            "Quella persona usa un altro server. Per vedervi dovete usare lo stesso.",
            "That person uses another server. To see each other you must use the same one.",
        )
        PairingProblem.AlreadyRegistered -> say(
            "Questo codice serve solo al primo telefono, e il tuo è già registrato.",
            "This code is only for the first phone, and yours is already registered.",
        )
        PairingProblem.NeedsInvite -> say(
            "Questo codice non contiene un invito. Fai aprire \"Aggiungi una persona\" sull'altro telefono e riprova.",
            "This code has no invitation. Have \"Add a person\" opened on the other phone and try again.",
        )
        PairingProblem.InviteExpired -> say(
            "Il codice è scaduto o è già stato usato. Fanne creare uno nuovo sull'altro telefono.",
            "The code has expired or has already been used. Have a new one made on the other phone.",
        )
        is PairingProblem.KeyChanged -> say(
            "Il codice dice di essere il telefono di $name, ma la chiave è diversa. Non condividere: chiedi a $name di reinstallare " +
                "Lanternkin e riprovate di persona.",
            "The code says it is $name's phone, but the key is different. Do not share: ask $name to reinstall Lanternkin and try again " +
                "in person.",
        )
        PairingProblem.UnknownPhone -> say(
            "L'altro telefono non è più registrato. Deve inquadrare un invito e poi mostrarti un codice nuovo.",
            "The other phone is no longer registered. It has to scan an invitation and then show you a new code.",
        )
        PairingProblem.NotRegistered -> say(
            "Il server non riconosce più questo telefono. Inquadra il codice di una persona che lo usa già.",
            "The server no longer recognises this phone. Scan the code of somebody who already uses it.",
        )
        is PairingProblem.Server -> if (error == ServerError.Unreachable) {
            say(
                "Il server non risponde. Controlla la connessione e riprova.",
                "The server is not answering. Check the connection and try again.",
            )
        } else {
            say("Il server ha avuto un problema. Riprova fra qualche minuto.", "The server had a problem. Try again in a few minutes.")
        }
        PairingProblem.Storage -> say(
            "Lanternkin non riesce a salvare i dati. Libera un po' di spazio e riprova.",
            "Lanternkin cannot save its data. Free up some space and try again.",
        )
    }
