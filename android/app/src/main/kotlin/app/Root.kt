package app

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.delay
import java.time.Instant

/** The screens above the map. */
enum class Destination { SETTINGS, FIGURE, STATUS, WATCHERS, PRIVACY, LICENSES }

/** Where one is. */
class Route {
    /** From the map to the screen in front. */
    var path by mutableStateOf(emptyList<Destination>())
        private set

    /** Adding somebody covers everything else. */
    var pairing by mutableStateOf<PairingStart?>(null)

    /** The app with made-up people, above the introduction. */
    var demo by mutableStateOf<AppModel?>(null)

    /** Closes the demonstration, for the screens inside it. */
    var leaveDemo: () -> Unit = {}

    fun open(place: Destination) {
        if (path.lastOrNull() != place) path = path + place
    }

    fun back() {
        path = path.dropLast(1)
    }

    fun backToMap() {
        path = emptyList()
    }
}

val LocalModel = staticCompositionLocalOf<AppModel> { error("Only inside the activity") }
val LocalRoute = staticCompositionLocalOf<Route> { error("Only inside the activity") }

/** The time, for the words that change on their own. */
@Composable
fun now(everyMs: Long = 5_000): Instant {
    val now by produceState(Instant.now(), everyMs) {
        while (true) {
            delay(everyMs)
            value = Instant.now()
        }
    }
    return now
}

@Composable
fun Root() {
    val model = LocalModel.current
    val route = LocalRoute.current
    val isHome = model.stage == AppModel.Stage.READY && (model.choices.isWelcomed || model.isDemo)
    LaunchedEffect(isHome) { if (!isHome) route.backToMap() }
    Box(Modifier.fillMaxSize().background(theme.background)) {
        Layer(isCovered = route.path.isNotEmpty() || route.pairing != null || route.demo != null) {
            when {
                // It is about to begin.
                model.isDemo && !isHome -> Unit
                model.stage == AppModel.Stage.WAITING -> UnreadablePage()
                isHome -> Home(isOnScreen = route.path.isEmpty() && route.pairing == null)
                else -> Welcome()
            }
        }
        Layer(isCovered = route.pairing != null) { Pages() }
        AnimatedVisibility(
            route.pairing != null, enter = slideInVertically { it }, exit = slideOutVertically { it },
        ) {
            // The first value stays: it is still there while the screen slides away.
            val start = remember { route.pairing } ?: return@AnimatedVisibility
            PairingFlow(start, model.myName.ifEmpty { model.choices.draftName }) {
                // The introduction ends with the first code.
                if (model.stage == AppModel.Stage.READY) model.choices.isWelcomed = true
                route.pairing = null
            }
        }
        route.demo?.let { demo -> DemoLayer(demo) { route.demo = null } }
    }
}

/** The same screens with another model, and with a way of their own: nothing passes from one to the other. */
@Composable
private fun DemoLayer(demo: AppModel, leave: () -> Unit) {
    val route = remember(demo) { Route().apply { leaveDemo = leave } }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(demo) { lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) { demo.runDemo() } }
    // Before the screens, so that theirs come first.
    BackHandler(onBack = leave)
    CompositionLocalProvider(LocalModel provides demo, LocalRoute provides route) { Root() }
}

/** What is under another screen is not read aloud. */
@Composable
private fun Layer(isCovered: Boolean, content: @Composable () -> Unit) =
    Box(if (isCovered) Modifier.fillMaxSize().clearAndSetSemantics {} else Modifier.fillMaxSize()) { content() }

@Composable
private fun Pages() {
    val route = LocalRoute.current
    // Whoever comes back finds a page where it was left. A page opened again starts from the top.
    val kept = rememberSaveableStateHolder()
    val seen = remember { mutableSetOf<List<Destination>>() }
    LaunchedEffect(route.path) {
        seen.filter { it != route.path.take(it.size) }.forEach { gone ->
            kept.removeState(gone.key)
            seen.remove(gone)
        }
        if (route.path.isNotEmpty()) seen += route.path
    }
    BackHandler(route.path.isNotEmpty()) { route.back() }
    AnimatedContent(
        route.path,
        transitionSpec = {
            if (targetState.size >= initialState.size) {
                slideInHorizontally { it } togetherWith (slideOutHorizontally { -it / 4 } + fadeOut())
            } else {
                (slideInHorizontally { -it / 4 } + fadeIn()) togetherWith slideOutHorizontally { it }
            }.apply { targetContentZIndex = targetState.size.toFloat() }
        },
        label = "pages",
    ) { path ->
        val page = path.lastOrNull() ?: return@AnimatedContent Box(Modifier.fillMaxWidth())
        kept.SaveableStateProvider(path.key) {
            when (page) {
                Destination.SETTINGS -> SettingsPage()
                Destination.FIGURE -> FigurePage()
                Destination.STATUS -> StatusPage()
                Destination.WATCHERS -> WatchersPage()
                Destination.PRIVACY -> PrivacyPage()
                Destination.LICENSES -> LicensesPage()
            }
        }
    }
}

private val List<Destination>.key get() = joinToString("/") { it.name }

/** The data cannot be read, although the phone is unlocked. */
@Composable
private fun UnreadablePage() {
    val model = LocalModel.current
    Page(
        say("Lanternkin non riesce a leggere i suoi dati", "Lanternkin cannot read its data"), leave = null,
        footer = { BigButton(say("Riprova", "Try again"), Modifier.fillMaxWidth()) { model.opened() } },
    ) {
        Body(
            say(
                "Finché non ci riesce non invia la tua posizione. Riavvia il telefono, sbloccalo e riapri l'app.",
                "Until it can, it does not send your location. Restart the phone, unlock it and open the app again.",
            ),
        )
    }
}
