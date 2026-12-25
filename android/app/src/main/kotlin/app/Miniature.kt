package app

import androidx.annotation.DrawableRes
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.ColorMatrix
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import app.porchlightmap.mobile.R
import kit.Figure

/** A person: the figure they chose, or the lamp with their initial. */
@Composable
fun Portrait(name: String, figure: Figure?, isLit: Boolean, size: Dp = 40.dp) {
    if (figure == null) return Lamp(name.initial, isLit, size = size)
    // Larger than a lamp, over the empty space around it: rows keep their height and names stay in line.
    Box(Modifier.size(size, size * 1.1f), Alignment.Center) {
        val width = size * 1.3f
        Miniature(figure, isLit, width, Modifier.requiredSize(width, Miniature.height(width)))
    }
}

/** The drawings made by figures/build.mjs, with the middle of the base at (43, 81). */
object Miniature {
    const val WIDTH = 86f
    const val HEIGHT = 94f
    val GROUND = Offset(43f, 81f)

    fun height(width: Dp) = width * (HEIGHT / WIDTH)

    /** How far the middle of the base is from the top. */
    fun ground(width: Dp) = width * (GROUND.y / WIDTH)
}

/** A figure on its base. The base is the lamp: lit when the phone is speaking, dashed when it is not. */
@Composable
fun Miniature(figure: Figure, isLit: Boolean, width: Dp, modifier: Modifier = Modifier) {
    val theme = theme
    Image(
        painterResource(figure.drawing), contentDescription = null,
        modifier.size(width, Miniature.height(width)).drawBehind { base(theme, isLit) },
        colorFilter = if (isLit) null else FADED,
    )
}

private fun DrawScope.base(theme: Theme, isLit: Boolean) = scale(size.width / Miniature.WIDTH, Offset.Zero) {
    val top = Rect(Offset(Miniature.GROUND.x - 28, Miniature.GROUND.y - 7), Size(56f, 14f))
    val side = Path().apply {
        moveTo(top.left, top.center.y)
        lineTo(top.left, top.center.y + 5)
        cubicTo(top.left, top.center.y + 14, top.right, top.center.y + 14, top.right, top.center.y + 5)
        lineTo(top.right, top.center.y)
        close()
    }
    drawPath(side, if (isLit) theme.lampSide else theme.off)
    drawOval(if (isLit) theme.lamp else theme.offBase, top.topLeft, top.size)
    drawOval(
        if (isLit) theme.lampEdge.copy(alpha = 0.5f) else theme.off, top.topLeft, top.size,
        style = Stroke(if (isLit) 1f else 1.6f, pathEffect = if (isLit) null else PathEffect.dashPathEffect(floatArrayOf(4f, 3f))),
    )
}

/** Grey and pale. It mixes the drawing with its light outline: a dark figure would weigh more than a lit one. */
private val FADED = run {
    val grey = ColorMatrix().apply { setToSaturation(0f) }
    // Less contrast around the middle, and then lighter.
    val lift = 255 * (0.5f * (1 - 0.6f) + 0.18f)
    val pale = ColorMatrix(
        floatArrayOf(
            0.6f, 0f, 0f, 0f, lift,
            0f, 0.6f, 0f, 0f, lift,
            0f, 0f, 0.6f, 0f, lift,
            0f, 0f, 0f, 1f, 0f,
        ),
    )
    pale.timesAssign(grey)
    ColorFilter.colorMatrix(pale)
}

@get:DrawableRes
private val Figure.drawing: Int
    get() = when (this) {
        Figure.ARCHMAGE -> R.drawable.figure_archmage
        Figure.RANGER -> R.drawable.figure_ranger
        Figure.DWARF -> R.drawable.figure_dwarf
        Figure.DRAGON -> R.drawable.figure_dragon
        Figure.KNIGHT -> R.drawable.figure_knight
        Figure.MECH -> R.drawable.figure_mech
        Figure.ASTRONAUT -> R.drawable.figure_astronaut
        Figure.XENO -> R.drawable.figure_xeno
        Figure.HORROR -> R.drawable.figure_horror
        Figure.HACKER -> R.drawable.figure_hacker
        Figure.VIGILANTE -> R.drawable.figure_vigilante
        Figure.RONIN -> R.drawable.figure_ronin
    }

val Figure.title: String
    get() = when (this) {
        Figure.ARCHMAGE -> say("Arcimago", "Archmage")
        Figure.RANGER -> say("Ranger elfica", "Elven ranger")
        Figure.DWARF -> say("Nano guerriero", "Dwarf warrior")
        Figure.DRAGON -> say("Drago", "Dragon")
        Figure.KNIGHT -> say("Cavaliere spaziale", "Space knight")
        Figure.MECH -> "Mech"
        Figure.ASTRONAUT -> say("Astronauta", "Astronaut")
        Figure.XENO -> "Xeno"
        Figure.HORROR -> say("Orrore cosmico", "Cosmic horror")
        Figure.HACKER -> "Hacker"
        Figure.VIGILANTE -> "Vigilante"
        Figure.RONIN -> "Ronin"
    }
