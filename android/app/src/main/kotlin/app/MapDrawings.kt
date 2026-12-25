package app

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import androidx.compose.ui.graphics.asAndroidPath
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.graphics.vector.PathParser
import androidx.core.graphics.createBitmap
import kotlin.math.roundToInt

/** The drawings that the map styles ask for by name. */
object MapDrawings {
    private const val INK = 0xFF8A7A70.toInt()

    /** Repeated over the woods. The trees stay inside the tile, so that no edge shows. */
    private val TREES = listOf(14f to 26f, 46f to 36f, 22f to 58f)

    /** On a square of 20, inside the circle. Solid, and then drawn as lines. */
    private val PLACES = mapOf(
        "place_transport" to Glyph(
            "M7.2 5.200h5.600a1.200 1.200 0 0 1 1.200 1.200v5.400a1.200 1.200 0 0 1-1.200 1.200H7.200A1.200 1.200 0 0 1 6 11.800V6.400A1.200 1.200 0 0 1 7.200 5.200z" +
                "M7.400 6.800v2.600h5.200V6.800z",
            "M7.800 13.400l-1.100 1.500M12.200 13.400l1.100 1.500",
        ),
        "place_health" to Glyph("M8.600 5.500h2.800v3.100h3.100v2.800h-3.100v3.100H8.600v-3.100H5.500V8.600h3.100z"),
        "place_culture" to Glyph("M10 5l5 2.800H5zM5.300 13.600h9.400V15H5.300z", "M6.700 8.800v4M10 8.800v4M13.300 8.800v4"),
        "place_services" to Glyph("M10 5.200a1.100 1.100 0 1 1 0 2.200a1.100 1.100 0 1 1 0-2.200z", "M8.900 9.100H10.200V14M8.600 14.200h3.200"),
        "place_green" to Glyph("M10 4.800a3.700 3.700 0 0 1 1.800 6.900H8.200A3.700 3.700 0 0 1 10 4.800z", "M10 11v4"),
        "place_food" to Glyph("M12.200 5.200c1.300.6 1.700 2.400 1.500 4.700h-1.500z", "M12.500 9v5.800M7.500 8.500v6.300M6.200 5.400v2.200a1.300 1.300 0 0 0 2.600 0V5.400M7.500 5.400v3"),
        "place_shops" to Glyph("M6 7.800h8l.6 6.800H5.400z", "M8 8.500V7a2 2 0 0 1 4 0v1.500"),
    )

    private class Glyph(val solid: String, val lines: String = "")

    /** "peak", or a drawing in the colours of one style: "porchlight-dark/place_food". */
    fun image(name: String, context: Context): Bitmap? = when (name) {
        "peak" -> draw(context, 40, 28) {
            drawPath(path("M2 26L18 2 23 11 26 8 38 26"), stroke(INK, 1.6f))
            drawPath(path("M19 8L15 19M22 13L20 22"), stroke(INK, 1.1f))
        }
        "trees" -> draw(context, 64, 64) {
            for ((x, y) in TREES) drawPath(path("M$x ${y}v-5M${x - 5} ${y - 5}c-3-6 2-9 5-12c3 3 8 6 5 12z"), stroke(INK, 1.2f))
        }
        else -> {
            val theme = Theme.ALL.firstOrNull { name.startsWith(it.map + "/") }
            if (theme == null) null else detail(name.substringAfter('/'), theme, context)
        }
    }

    private fun detail(name: String, theme: Theme, context: Context): Bitmap? {
        if (name == "one_way") return draw(context, 12, 12) { drawPath(path("M1.500 6h8.500M7 3l3 3-3 3"), stroke(theme.soft.toArgb(), 1.7f)) }
        val glyph = PLACES[name] ?: return null
        val sheet = theme.sheet.toArgb()
        return draw(context, 20, 20) {
            drawCircle(10f, 10f, 10f, fill(sheet))
            // One quiet colour for every place, paler than anybody on the map: the bright ones are for the people.
            drawCircle(10f, 10f, 9f, fill(theme.soft.copy(alpha = if (theme.isDark) 0.55f else 0.72f).toArgb()))
            drawPath(path(glyph.solid).apply { fillType = android.graphics.Path.FillType.EVEN_ODD }, fill(sheet))
            if (glyph.lines.isNotEmpty()) drawPath(path(glyph.lines), stroke(sheet, 1.2f))
        }
    }

    /** The map reads the density of the picture, and shows it as large as it was meant. */
    private fun draw(context: Context, width: Int, height: Int, content: Canvas.() -> Unit): Bitmap {
        val metrics = context.resources.displayMetrics
        val bitmap = createBitmap((width * metrics.density).roundToInt(), (height * metrics.density).roundToInt())
        bitmap.density = metrics.densityDpi
        Canvas(bitmap).apply { scale(metrics.density, metrics.density) }.content()
        return bitmap
    }

    private fun path(data: String) = PathParser().parsePathString(data).toPath().asAndroidPath()

    private fun fill(color: Int) = Paint(Paint.ANTI_ALIAS_FLAG).apply { this.color = color }

    private fun stroke(color: Int, width: Float) = fill(color).apply {
        style = Paint.Style.STROKE
        strokeWidth = width
        strokeCap = Paint.Cap.ROUND
        strokeJoin = Paint.Join.ROUND
    }
}
