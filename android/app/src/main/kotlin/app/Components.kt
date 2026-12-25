package app

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.text.BreakIterator

fun Modifier.sized(size: Dp) = this.size(size)

/** The text is so large that things side by side no longer fit. */
val isTextHuge @Composable get() = LocalConfiguration.current.fontScale >= 1.5f

/** A length that must not grow with the text: a letter inside a drawing. */
@Composable
fun Dp.fixed() = with(LocalDensity.current) { toSp() }

// Words

@Composable
fun Title(text: String, modifier: Modifier = Modifier, isPage: Boolean = false) =
    Text(text, modifier.semantics { heading() }, style = theme.title(if (isPage) 32.sp else 26.sp))

@Composable
fun Body(text: String, modifier: Modifier = Modifier, style: TextStyle = Letters.body) = Text(text, modifier, style = style)

@Composable
fun Body(text: AnnotatedString, modifier: Modifier = Modifier, style: TextStyle = Letters.body) = Text(text, modifier, style = style)

@Composable
fun Soft(text: String, modifier: Modifier = Modifier, style: TextStyle = Letters.body) = Text(text, modifier, color = theme.soft, style = style)

/** `**A word**` in bold. */
fun marked(text: String): AnnotatedString = AnnotatedString.Builder().apply {
    text.split("**").forEachIndexed { index, part ->
        if (index % 2 == 1) pushStyle(SpanStyle(fontWeight = FontWeight.SemiBold))
        append(part)
        if (index % 2 == 1) pop()
    }
}.toAnnotatedString()

// People

/** The letter in the lamp. A first emoji stays whole. */
val String.initial: String
    get() {
        val characters = BreakIterator.getCharacterInstance().apply { setText(this@initial) }
        characters.first()
        val end = characters.next()
        return if (end == BreakIterator.DONE) "?" else substring(0, end).uppercase(Words.locale)
    }

/** Somebody as a lamp: lit when their phone is speaking, an empty outline when it is not. */
@Composable
fun Lamp(
    text: String, isLit: Boolean, modifier: Modifier = Modifier, size: Dp = 40.dp,
    /** On the map the outline is dashed and filled, to be seen over the streets. */
    isOnMap: Boolean = false,
) {
    val theme = theme
    Box(
        modifier.size(size).clearAndSetSemantics {}.drawBehind {
            val radius = this.size.minDimension / 2
            if (isLit) drawCircle(theme.lamp) else if (isOnMap) drawCircle(theme.sheet)
            val width = (if (isOnMap) 3.dp else 2.dp).toPx()
            val dash = if (isOnMap && !isLit) PathEffect.dashPathEffect(floatArrayOf(5.dp.toPx(), 4.dp.toPx())) else null
            if (isOnMap || !isLit) {
                drawCircle(if (isLit) theme.lampEdge else theme.off, radius - width / 2, style = Stroke(width, pathEffect = dash))
            }
        },
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text, color = if (isLit) theme.onLamp else theme.soft, fontSize = (size * 0.42f).fixed(), fontWeight = FontWeight.Bold,
            lineHeight = (size * 0.5f).fixed(), maxLines = 1, softWrap = false,
        )
    }
}

/** My lamp and theirs, one beside the other. */
@Composable
fun TwoLamps(name: String) = Row(
    Modifier.fillMaxWidth().padding(vertical = 8.dp), Arrangement.spacedBy(18.dp, Alignment.CenterHorizontally),
) {
    Lamp(say("Tu", "You"), isLit = true, size = 84.dp)
    Lamp(name.initial, isLit = true, size = 84.dp)
}

// Buttons

enum class Kind { MAIN, QUIET, LAMP }

@Composable
fun BigButton(
    text: String, modifier: Modifier = Modifier, icon: ImageVector? = null, kind: Kind = Kind.MAIN, isEnabled: Boolean = true,
    label: String? = null, onClick: () -> Unit,
) {
    val theme = theme
    val (back, front) = when (kind) {
        Kind.MAIN -> theme.ink to theme.background
        Kind.QUIET -> theme.fill to theme.ink
        Kind.LAMP -> theme.lamp to theme.onLamp
    }
    val strength by animateFloatAsState(if (isEnabled) 1f else 0.45f, label = "button")
    Surface(
        onClick, modifier.alpha(strength).semantics { if (label != null) contentDescription = label }, isEnabled,
        RoundedCornerShape(16.dp), back, front,
    ) {
        Row(
            Modifier.heightIn(min = 52.dp).padding(horizontal = 18.dp, vertical = 12.dp),
            Arrangement.spacedBy(9.dp, Alignment.CenterHorizontally), Alignment.CenterVertically,
        ) {
            if (icon != null) Sign(icon, size = 20.dp)
            Text(text, style = Letters.strong, textAlign = TextAlign.Center, modifier = if (label == null) Modifier else Modifier.clearAndSetSemantics {})
        }
    }
}

/** A round button over the map. */
@Composable
fun FloatingButton(label: String, icon: ImageVector, modifier: Modifier = Modifier, hasDot: Boolean = false, onClick: () -> Unit) {
    Box(modifier) {
        Surface(
            onClick, Modifier.size(48.dp).semantics { contentDescription = label }, shape = CircleShape, color = theme.float,
            contentColor = theme.ink, shadowElevation = 5.dp,
        ) {
            Box(contentAlignment = Alignment.Center) { Sign(icon) }
        }
        if (hasDot) {
            Box(Modifier.align(Alignment.TopEnd).size(14.dp).background(theme.float, CircleShape).padding(2.dp).background(Theme.WARNING, CircleShape))
        }
    }
}

/** The round button that leaves a screen. */
@Composable
private fun LeaveButton(icon: ImageVector, label: String, onClick: () -> Unit) = Surface(
    onClick, Modifier.size(48.dp).semantics { contentDescription = label }, shape = CircleShape, color = theme.fill, contentColor = theme.ink,
) {
    Box(contentAlignment = Alignment.Center) { Sign(icon) }
}

/** Small, beside a row. */
@Composable
fun SmallButton(text: String, label: String, color: Color = theme.ink, onClick: () -> Unit) = Surface(
    onClick, Modifier.semantics { contentDescription = label }, shape = RoundedCornerShape(14.dp), color = theme.fill, contentColor = color,
) {
    Box(Modifier.heightIn(min = 48.dp).padding(horizontal = 14.dp), Alignment.Center) {
        Text(text, Modifier.clearAndSetSemantics {}, style = Letters.small.copy(fontWeight = FontWeight.SemiBold))
    }
}

// Screens

/** A whole screen: a button to leave it, a large title, content that scrolls, and buttons at the bottom. */
@Composable
fun Page(
    title: String, leave: (() -> Unit)?, leaveIcon: ImageVector = Icons.back, leaveLabel: String = say("Indietro", "Back"),
    footer: (@Composable ColumnScope.() -> Unit)? = null, content: @Composable ColumnScope.() -> Unit,
) {
    // A screen reader says the title when the screen changes.
    Surface(Modifier.fillMaxSize().semantics { paneTitle = title }, color = theme.background, contentColor = theme.ink) {
        Column(Modifier.safeDrawingPadding(), horizontalAlignment = Alignment.CenterHorizontally) {
            Column(
                Modifier.weight(1f).verticalScroll(rememberScrollState()).widthIn(max = 640.dp).fillMaxWidth()
                    .padding(horizontal = 20.dp, vertical = 12.dp),
                Arrangement.spacedBy(20.dp),
            ) {
                if (leave != null) LeaveButton(leaveIcon, leaveLabel, leave)
                Title(title, isPage = true)
                content()
            }
            if (footer != null) {
                Column(
                    Modifier.widthIn(max = 640.dp).fillMaxWidth().padding(start = 20.dp, end = 20.dp, top = 10.dp, bottom = 12.dp),
                    Arrangement.spacedBy(10.dp), content = footer,
                )
            }
        }
    }
}

/**
 * The panel at the bottom of the map. Only the content scrolls: the buttons must never end up out of
 * sight. With a large text on a low screen they would leave no room, and then everything scrolls.
 */
@Composable
fun Panel(maxHeight: Dp, modifier: Modifier = Modifier, buttons: (@Composable ColumnScope.() -> Unit)? = null, content: @Composable ColumnScope.() -> Unit) {
    val shape = RoundedCornerShape(topStart = 26.dp, topEnd = 26.dp)
    Column(
        modifier.fillMaxWidth().shadow(14.dp, shape).background(theme.sheet, shape).navigationBarsPadding()
            .heightIn(max = maxHeight).padding(top = 14.dp, bottom = 10.dp),
    ) {
        val isLow = maxHeight < 200.dp * LocalConfiguration.current.fontScale
        Column(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState()).padding(horizontal = 20.dp)) {
            content()
            if (isLow) buttons?.invoke(this)
        }
        if (buttons != null && !isLow) Column(Modifier.padding(horizontal = 20.dp), content = buttons)
    }
}

/** Says something in a box of its own. */
@Composable
fun Note(text: String) = Text(text, Modifier.fillMaxWidth().background(theme.fill, RoundedCornerShape(18.dp)).padding(16.dp), style = Letters.body)

/** Says what went wrong, and offers what can help. */
@Composable
fun ProblemCard(text: AnnotatedString, modifier: Modifier = Modifier, action: String? = null, onClick: () -> Unit = {}) = Themed(Theme.DAY) {
    Column(
        modifier.fillMaxWidth().background(Theme.PROBLEM, RoundedCornerShape(22.dp)).padding(18.dp), Arrangement.spacedBy(14.dp),
    ) {
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Sign(Icons.warning, Modifier.padding(top = 1.dp))
            Text(text, Modifier.semantics { liveRegion = LiveRegionMode.Polite })
        }
        if (action != null) BigButton(action, Modifier.fillMaxWidth(), onClick = onClick)
    }
}

@Composable
fun ProblemCard(text: String, modifier: Modifier = Modifier, retry: (() -> Unit)? = null) =
    ProblemCard(AnnotatedString(text), modifier, if (retry == null) null else say("Riprova", "Try again"), retry ?: {})

/** "Batteria  62%". When the two do not fit, the value goes below its label. */
@Composable
fun FactRow(label: String, value: String) {
    Column(Modifier.semantics(mergeDescendants = true) {}) {
        RowOrColumn(Modifier.padding(vertical = 11.dp), 12.dp, 2.dp, grows = { it == 0 }) {
            Soft(label)
            Text(value, style = Letters.strong)
        }
        Divider()
    }
}

@Composable
fun Divider() = Box(Modifier.fillMaxWidth().heightIn(min = 1.dp, max = 1.dp).background(theme.line))

/** Asks before something that cannot be undone. */
@Composable
fun Question(title: String, text: String, yes: String, onYes: () -> Unit, onNo: () -> Unit) = AlertDialog(
    onDismissRequest = onNo,
    title = { Text(title, style = theme.title(22.sp)) },
    text = { Text(text, Modifier.verticalScroll(rememberScrollState()), style = Letters.body) },
    confirmButton = { TextButton(onYes) { Text(yes, color = theme.danger, style = Letters.strong) } },
    dismissButton = { TextButton(onNo) { Text(say("Annulla", "Cancel"), style = Letters.strong) } },
    containerColor = theme.sheet,
)

// Layout

/**
 * Side by side when everything fits on one line, and otherwise one below the other. Those that
 * [grows] share the room left.
 */
@Composable
fun RowOrColumn(
    modifier: Modifier = Modifier, spacing: Dp = 10.dp, below: Dp = 10.dp, grows: (Int) -> Boolean = { true }, content: @Composable () -> Unit,
) = Layout(content, modifier.fillMaxWidth()) { items, limits ->
    val width = limits.maxWidth
    val natural = items.map { it.maxIntrinsicWidth(Constraints.Infinity) }
    val gaps = spacing.roundToPx() * (items.size - 1).coerceAtLeast(0)
    val growing = items.indices.filter(grows)
    val left = width - gaps - natural.filterIndexed { index, _ -> index !in growing }.sum()
    val share = if (growing.isEmpty()) 0 else left / growing.size
    val fits = left >= 0 && growing.all { natural[it] <= share }
    if (fits) {
        val height = items.indices.maxOfOrNull { items[it].minIntrinsicHeight(if (it in growing) share else natural[it]) } ?: 0
        val placed = items.mapIndexed { index, item ->
            val own = if (index in growing) share else natural[index]
            item.measure(Constraints(minWidth = own, maxWidth = own, minHeight = 0, maxHeight = maxOf(height, 0)))
        }
        layout(width, placed.maxOfOrNull { it.height } ?: 0) {
            var x = 0
            for (item in placed) {
                item.placeRelative(x, (placed.maxOf { it.height } - item.height) / 2)
                x += item.width + spacing.roundToPx()
            }
        }
    } else {
        val placed = items.map { it.measure(Constraints(minWidth = width, maxWidth = width)) }
        layout(width, placed.sumOf { it.height } + below.roundToPx() * (placed.size - 1)) {
            var y = 0
            for (item in placed) {
                item.placeRelative(0, y)
                y += item.height + below.roundToPx()
            }
        }
    }
}
