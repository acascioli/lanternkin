package kit

import kotlin.math.PI
import kotlin.math.asinh
import kotlin.math.atan
import kotlin.math.floor
import kotlin.math.log2
import kotlin.math.pow
import kotlin.math.sinh
import kotlin.math.tan

/** The piece of map inside the app, which ends: the screen must stay within it. */
object DemoMap {
    /** Where the middle of the screen can be. */
    data class Reach(val south: Double, val west: Double, val north: Double, val east: Double)

    /** The tiles in the app are four of level 12, and those inside them. */
    private const val LEVEL = 12
    private const val SIDE = 2.0
    private const val TILE = 512.0
    private val COUNT = 2.0.pow(LEVEL)
    private val WEST = column(12.394)
    private val NORTH = row(41.967)

    /** The zoom that fills a screen of so many dp, or the one of the first tiles. */
    fun widest(width: Double, height: Double) = maxOf(LEVEL.toDouble(), LEVEL + log2(maxOf(width, height) / (SIDE * TILE)))

    fun reach(zoom: Double, width: Double, height: Double): Reach {
        val tile = TILE * 2.0.pow(zoom - LEVEL)
        val x = within(WEST, width / tile)
        val y = within(NORTH, height / tile)
        return Reach(latitude(y.endInclusive), longitude(x.start), latitude(y.start), longitude(x.endInclusive))
    }

    /** From half a screen after the beginning to half a screen before the end, counted in tiles. */
    private fun within(start: Double, screen: Double): ClosedFloatingPointRange<Double> {
        val margin = minOf(screen, SIDE) / 2
        return start + margin..start + SIDE - margin
    }

    private fun column(lon: Double) = floor((lon + 180) / 360 * COUNT)
    private fun row(lat: Double) = floor((1 - asinh(tan(lat * PI / 180)) / PI) / 2 * COUNT)
    private fun longitude(column: Double) = column / COUNT * 360 - 180
    private fun latitude(row: Double) = atan(sinh(PI * (1 - 2 * row / COUNT))) * 180 / PI
}
