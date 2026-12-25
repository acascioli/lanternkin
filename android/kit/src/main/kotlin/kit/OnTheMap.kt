package kit

import java.util.Locale
import kotlin.math.IEEErem
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.sin

/**
 * Where the top of the phone points, as drawn on a map with the north above.
 *
 * [angle] is in degrees clockwise from the north. It can pass 360 or go below zero, so that a
 * drawing that follows it always turns the short way. [halfWidth] is half the opening of the cone,
 * in degrees: wider when the compass is less sure.
 */
@ConsistentCopyVisibility
data class Facing private constructor(val angle: Double, val halfWidth: Double) {
    companion object {
        /** Null when the direction is not known well enough to be shown. */
        fun of(north: Double, accuracy: Double, after: Facing?): Facing? {
            if (north !in 0.0..360.0 || accuracy !in 0.0..90.0) return null
            val angle = if (after == null) north else after.angle + (north - after.angle).IEEErem(360.0)
            return Facing(angle, accuracy.coerceIn(25.0, 60.0))
        }
    }
}

/** A point of the screen, a distance on it, or the room that something takes. */
data class Point(val x: Double, val y: Double)

/** Keeps the pins of people in the same place apart from each other. */
object PinLayout {
    private const val PER_ROW = 4

    /**
     * How far to move each pin, in the order given. The caller keeps the order fixed, so that
     * people do not swap places while the map moves. [spacing] is the room each one takes: beside,
     * and above or below.
     */
    fun shifts(points: List<Point>, spacing: Point): List<Point> {
        val shifts = MutableList(points.size) { Point(0.0, 0.0) }
        val left = points.indices.toMutableList()
        while (left.isNotEmpty()) {
            val group = mutableListOf(left.removeFirst())
            var next = 0
            while (next < group.size) {
                val from = points[group[next++]]
                val near = left.filter { hypot((points[it].x - from.x) / spacing.x, (points[it].y - from.y) / spacing.y) < 1 }
                group += near
                left -= near.toSet()
            }
            if (group.size > 1) place(group.sorted(), points, spacing, shifts)
        }
        return shifts
    }

    private fun place(group: List<Int>, points: List<Point>, spacing: Point, shifts: MutableList<Point>) {
        val middle = Point(group.sumOf { points[it].x } / group.size, group.sumOf { points[it].y } / group.size)
        val rows = (group.size + PER_ROW - 1) / PER_ROW
        for ((place, index) in group.withIndex()) {
            val row = place / PER_ROW
            val inRow = minOf(PER_ROW, group.size - row * PER_ROW)
            val x = middle.x + (place % PER_ROW - (inRow - 1) / 2.0) * spacing.x
            val y = middle.y + (row - (rows - 1) / 2.0) * spacing.y
            shifts[index] = Point(x - points[index].x, y - points[index].y)
        }
    }
}

/** A place that can always be drawn. The numbers come from other phones. */
@ConsistentCopyVisibility
data class Place private constructor(val lat: Double, val lon: Double) {
    /** The corners of a circle of so many metres, starting from the north. */
    fun circle(metres: Double, points: Int): List<Place> {
        val north = (if (metres.isFinite()) metres.coerceIn(0.0, WIDEST) else 0.0) / 111_320
        val east = north / maxOf(0.05, cos(lat * PI / 180))
        return List(points) { step ->
            val angle = step.toDouble() / points * 2 * PI
            of(lat + north * cos(angle), lon + east * sin(angle))
        }
    }

    companion object {
        /** Where the square map of the world ends. */
        private const val EDGE = 85.0

        /** The most that a phone declares when it sends its own. */
        private const val WIDEST = 1e6

        fun of(lat: Double, lon: Double) = Place(
            if (lat.isFinite()) lat.coerceIn(-EDGE, EDGE) else 0.0, if (lon.isFinite()) lon.coerceIn(-540.0, 540.0) else 0.0,
        )
    }
}

/** An app that can lead to a person. None of them ever gets the name. */
enum class Navigator(
    /** Null for whatever else opens a place: Android asks which one. */
    val packageName: String?,
) {
    GOOGLE_MAPS("com.google.android.apps.maps"),
    WAZE("com.waze"),
    HERE_WEGO("com.here.app.maps"),
    OTHER(null);

    /** From where the phone is. */
    fun directions(latE7: Int, lonE7: Int): String {
        val place = String.format(Locale.ROOT, "%.7f,%.7f", latE7 / 1e7, lonE7 / 1e7)
        return when (this) {
            GOOGLE_MAPS -> "google.navigation:q=$place"
            WAZE -> "waze://?ll=$place&navigate=yes"
            // The only link HERE documents. It is also a web page: open it only with that app.
            HERE_WEGO -> "https://share.here.com/r/mylocation/$place?m=d"
            OTHER -> "geo:$place?q=$place"
        }
    }
}
