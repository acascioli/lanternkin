package app

import androidx.compose.material3.Icon
import androidx.compose.material3.LocalContentColor
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.addPathNodes
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

/** The signs on the buttons, drawn for Lanternkin on a square of 24: one stroke, round ends. */
object Icons {
    val back = lines("M15 5l-7 7 7 7")
    val next = lines("M9.500 6l6 6-6 6")
    val choose = lines("M8 9.500l4-4 4 4M8 14.500l4 4 4-4")
    val close = lines("M6 6l12 12M18 6L6 18")
    val check = lines("M5 12.500l4.500 4.500L19 7.500")
    val settings = lines("M4 7h8M17 7h3M4 12h2M11 12h9M4 17h9M18 17h2", circle(14.5, 7.0, 2.5), circle(8.5, 12.0, 2.5), circle(15.5, 17.0, 2.5))
    val everybody = lines("M4 9V6a2 2 0 0 1 2-2h3M15 4h3a2 2 0 0 1 2 2v3M20 15v3a2 2 0 0 1-2 2h-3M9 20H6a2 2 0 0 1-2-2v-3", solid = circle(12.0, 12.0, 3.2))
    val eye = lines("M2.500 12C5 7.700 8.300 5.500 12 5.500S19 7.700 21.500 12C19 16.300 15.700 18.500 12 18.500S5 16.300 2.500 12z", circle(12.0, 12.0, 3.0))
    val pause = lines("", solid = "M7 5.500h3.200v13H7zM13.800 5.500H17v13h-3.200z")
    val play = lines("", solid = "M8 5.200v13.600L19 12z")
    val addPerson = lines("M3 19.500c.6-3.700 3-5.700 6.300-5.700s5.700 2 6.300 5.700M18.500 7.500v6M15.500 10.500h6", circle(9.3, 7.8, 3.3))
    val code = lines("M4 4h6v6H4zM14 4h6v6h-6zM4 14h6v6H4zM14 14h2.500M20 14v2.500M14 20v-2.500h3M20 20h-.5")
    val scan = lines("M4 9V6a2 2 0 0 1 2-2h3M15 4h3a2 2 0 0 1 2 2v3M20 15v3a2 2 0 0 1-2 2h-3M9 20H6a2 2 0 0 1-2-2v-3M8 12h8")
    val refresh = lines("M19.500 12a7.500 7.500 0 1 1-2.300-5.400M19.500 3.500v4h-4")
    val bell = lines("M6 16.500V11a6 6 0 0 1 12 0v5.500l1.500 1.500h-15zM10 20.500h4")
    val go = lines("", solid = "M12 3l7.500 17.500L12 16.800 4.500 20.500z")
    val warning = lines("M12 4L2.800 19.500h18.400zM12 10v4.200M12 16.900v.1")
    val server = lines("M4 5h16v6H4zM4 13h16v6H4zM7.500 8v.1M7.500 16v.1")
    val lock = lines("M8 10.500V8a4 4 0 0 1 8 0v2.500", solid = "M6.500 10.500h11a1.500 1.500 0 0 1 1.500 1.500v6.500a1.500 1.500 0 0 1-1.500 1.500h-11A1.500 1.500 0 0 1 5 18.500V12a1.500 1.500 0 0 1 1.500-1.500z")
    val place = lines("M12 21c4.700-4.800 7-8.400 7-11.300a7 7 0 0 0-14 0C5 12.600 7.300 16.200 12 21z", circle(12.0, 9.8, 2.4))
    val placeOff = lines("M12 21c4.700-4.800 7-8.400 7-11.300a7 7 0 0 0-14 0C5 12.600 7.300 16.200 12 21zM4 3.500l16 17")
    val battery = lines("M3 8.500a1.500 1.500 0 0 1 1.500-1.500h13A1.500 1.500 0 0 1 19 8.500v7a1.500 1.500 0 0 1-1.500 1.500h-13A1.500 1.500 0 0 1 3 15.500zM21.500 10.500v3", solid = "M6 10h7v4H6z")

    private fun circle(x: Double, y: Double, r: Double) = "M${x - r} ${y}a$r $r 0 1 0 ${2 * r} 0a$r $r 0 1 0 ${-2 * r} 0z"

    private fun lines(vararg strokes: String, solid: String = ""): ImageVector =
        ImageVector.Builder(defaultWidth = 24.dp, defaultHeight = 24.dp, viewportWidth = 24f, viewportHeight = 24f).apply {
            if (solid.isNotEmpty()) {
                addPath(
                    addPathNodes(solid), fill = SolidColor(Color.Black), stroke = SolidColor(Color.Black), strokeLineWidth = 1f,
                    strokeLineJoin = StrokeJoin.Round,
                )
            }
            addPath(
                addPathNodes(strokes.joinToString("")), stroke = SolidColor(Color.Black), strokeLineWidth = 2f,
                strokeLineCap = StrokeCap.Round, strokeLineJoin = StrokeJoin.Round,
            )
        }.build()
}

/** Never read aloud: the words next to it, or the label of its button, say the same. */
@Composable
fun Sign(icon: ImageVector, modifier: Modifier = Modifier, size: Dp = 22.dp, color: Color = LocalContentColor.current) {
    Icon(icon, contentDescription = null, modifier = modifier.then(Modifier.sized(size)), tint = color)
}
