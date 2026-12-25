package app

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import kit.Place

val PIN_WIDTH = 110.dp
val PIN_HEIGHT = 92.dp
private val DOT = 24.dp
private val LAMP = 44.dp
private val FIGURE = 59.dp
private val MINE = Color(0xFF17508F)

/** Without the name. */
val Pin.height: Dp get() = if (isMe) DOT else if (figure == null) LAMP else Miniature.height(FIGURE)

/** How far the place is from the top: the middle of the lamp, or of the base. */
val Pin.ground: Dp get() = if (isMe || figure == null) height / 2 else Miniature.ground(FIGURE)

/** The lamp or the figure, with its name. It has the room of [PIN_WIDTH] and [PIN_HEIGHT]. */
@Composable
fun PinLabel(pin: Pin, compass: Compass, select: () -> Unit) {
    val label = when {
        !pin.isMe -> "${pin.name}. ${pin.sentence}"
        pin.isLit -> say("La tua posizione", "Your location")
        else -> say("La tua ultima posizione", "Your last location")
    }
    Column(
        Modifier.clearAndSetSemantics {
            contentDescription = label
            if (!pin.isMe) {
                role = Role.Button
                onClick { select(); true }
            }
        },
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        when {
            pin.isMe -> Box(
                (if (pin.isLit) Modifier.facing(compass) else Modifier).size(DOT).shadow(2.dp, CircleShape).background(Color.White, CircleShape)
                    .padding(3.dp).background(if (pin.isLit) MINE else theme.off, CircleShape),
            )
            pin.figure != null -> Miniature(pin.figure, pin.isLit, FIGURE)
            else -> Lamp(pin.name.initial, pin.isLit, Modifier.shadow(2.dp, CircleShape), LAMP, isOnMap = true)
        }
        // It keeps its size: on the map larger names would cover each other.
        Text(
            pin.name,
            Modifier.padding(top = if (pin.figure == null) 4.dp else 1.dp).shadow(1.dp, RoundedCornerShape(50)).background(theme.sheet, RoundedCornerShape(50))
                .padding(horizontal = 8.dp, vertical = 2.dp),
            color = theme.ink, fontSize = 13.dp.fixed(), lineHeight = 16.dp.fixed(), fontWeight = FontWeight.SemiBold, maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

/** A beam of light from the middle of my dot. The map always has the north above. */
@Composable
private fun Modifier.facing(compass: Compass): Modifier {
    val facing = compass.facing ?: return this
    val angle by animateFloatAsState(facing.angle.toFloat(), tween(120, easing = LinearEasing), label = "facing")
    val half by animateFloatAsState(facing.halfWidth.toFloat(), tween(120, easing = LinearEasing), label = "width")
    val color = if (theme.isDark) Theme.NIGHT.action else MINE
    return drawBehind {
        val reach = 46.dp.toPx()
        val start = size.minDimension / 2 / reach
        val light = Brush.radialGradient(0f to color.copy(alpha = 0.75f), start to color.copy(alpha = 0.75f), 1f to color.copy(alpha = 0f), center = center, radius = reach)
        drawArc(light, angle - 90 - half, half * 2, useCenter = true, topLeft = center - Offset(reach, reach), size = Size(reach * 2, reach * 2))
    }
}

/** A new position is reached with a short movement. Returns where the pin is now. */
@Composable
fun slide(to: Place): () -> Place {
    val movement = remember { Movement(to) }
    LaunchedEffect(to) { movement.go(to) }
    return movement::now
}

/** With the numbers of Compose, which are short, a pin would tremble in the closest views. */
private class Movement(private var to: Place) {
    private var from = to
    private val progress = Animatable(1f)

    fun now(): Place {
        val part = progress.value.toDouble()
        return Place.of(from.lat + (to.lat - from.lat) * part, from.lon + (to.lon - from.lon) * part)
    }

    suspend fun go(place: Place) {
        if (place == to) return
        val start = now()
        progress.snapTo(0f)
        from = start
        to = place
        progress.animateTo(1f, tween(400))
    }
}
