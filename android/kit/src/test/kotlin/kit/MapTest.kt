package kit

import kotlin.math.abs
import kotlin.math.hypot
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class FacingTest {
    @Test
    fun nothingIsDrawnWhenTheCompassDoesNotKnow() {
        for ((north, accuracy) in listOf(-1.0 to 10.0, 90.0 to -1.0, 90.0 to 91.0, Double.NaN to 10.0)) {
            assertNull(Facing.of(north, accuracy, after = null))
        }
    }

    @Test
    fun theLessTheCompassKnowsTheWiderTheCone() {
        for ((accuracy, half) in listOf(0.0 to 25.0, 25.0 to 25.0, 40.0 to 40.0, 60.0 to 60.0, 90.0 to 60.0)) {
            assertEquals(half, Facing.of(90.0, accuracy, after = null)?.halfWidth)
        }
    }

    @Test
    fun itTurnsTheShortWayAroundTheNorth() {
        val west = assertNotNull(Facing.of(359.0, 10.0, after = null))
        val east = assertNotNull(Facing.of(1.0, 10.0, after = west))
        assertEquals(361.0, east.angle)
        assertEquals(358.0, Facing.of(358.0, 10.0, after = east)?.angle)
    }

    @Test
    fun afterManyTurnsItStillPointsTheRightWay() {
        val end = (0..<100).fold(null as Facing?) { before, step -> Facing.of(step * 50 % 360.0, 10.0, before) }
        assertEquals(99 * 50.0, end?.angle)
    }
}

class PinLayoutTest {
    private val square = Point(60.0, 60.0)
    private fun placed(points: List<Point>, spacing: Point = square) =
        points.zip(PinLayout.shifts(points, spacing)) { point, shift -> Point(point.x + shift.x, point.y + shift.y) }

    @Test
    fun pinsThatDoNotTouchStayWhereTheyAre() {
        val points = listOf(Point(0.0, 0.0), Point(60.0, 0.0), Point(0.0, 60.0))
        assertEquals(points, placed(points))
        assertTrue(PinLayout.shifts(emptyList(), square).isEmpty())
    }

    @Test
    fun twoPeopleAtHomeStandSideBySideInAFixedOrder() {
        // Around the middle of the group, which is x = 100.
        assertEquals(
            listOf(Point(-31.0, 0.0), Point(31.0, 0.0)), PinLayout.shifts(listOf(Point(101.0, 200.0), Point(99.0, 200.0)), square),
        )
    }

    @Test
    fun pinsChainedByOthersMakeOneGroup() {
        assertEquals(listOf(-10.0, 50.0, 110.0, 400.0), placed(listOf(0.0, 50.0, 100.0, 400.0).map { Point(it, 0.0) }).map { it.x })
    }

    @Test
    fun moreThanFourGoOnASecondRow() {
        val placed = placed(List(5) { Point(200.0, 300.0) })
        assertEquals(setOf(270.0, 330.0), placed.map { it.y }.toSet())
        for ((i, a) in placed.withIndex()) for (b in placed.drop(i + 1)) assertTrue(hypot(a.x - b.x, a.y - b.y) >= 60)
    }

    /** A figure is taller than it is wide: it needs more room above than beside. */
    @Test
    fun figuresKeepTheirDistanceByWidthAndByHeight() {
        val tall = Point(60.0, 90.0)
        val apart = listOf(Point(0.0, 0.0), Point(60.0, 0.0), Point(0.0, 90.0))
        assertEquals(apart, placed(apart, tall))
        assertEquals(
            listOf(Point(-30.0, 40.0), Point(30.0, -40.0)), PinLayout.shifts(listOf(Point(0.0, 0.0), Point(0.0, 80.0)), tall),
        )
    }
}

class PlaceTest {
    @Test
    fun aCircleHasTheRadiusAskedFor() {
        val corners = Place.of(42.0, 12.0).circle(metres = 1_113.2, points = 4)
        assertEquals(4, corners.size)
        assertEquals(42.01, corners[0].lat, 1e-9)
        assertEquals(12.0, corners[0].lon, 1e-9)
        // A degree of longitude is shorter than one of latitude: at 42 degrees, by a quarter.
        assertEquals(12.013456, corners[1].lon, 1e-6)
    }

    /** The numbers come from other phones, and the map may stop the app when a latitude is beyond the poles. */
    @Test
    fun nonsenseNeverLeavesTheMap() {
        val infinite = Double.POSITIVE_INFINITY
        for ((lat, lon, metres) in listOf(
            Triple(90.0, 0.0, 10.0), Triple(-90.0, 0.0, 10.0), Triple(89.99, 180.0, 5_000.0), Triple(42.0, 12.0, 4.3e9),
            Triple(Double.NaN, 12.0, 10.0), Triple(42.0, infinite, 10.0), Triple(42.0, 12.0, Double.NaN),
            Triple(42.0, 12.0, infinite), Triple(42.0, 12.0, -5.0),
        )) {
            val place = Place.of(lat, lon)
            for (corner in place.circle(metres, points = 72) + place) assertTrue(abs(corner.lat) <= 85 && abs(corner.lon) <= 540)
        }
    }
}

class NavigatorTest {
    @Test
    fun everyAppGetsTheLinkItUnderstands() {
        fun link(navigator: Navigator) = navigator.directions(418_902_100, 124_922_300)
        assertEquals("google.navigation:q=41.8902100,12.4922300", link(Navigator.GOOGLE_MAPS))
        assertEquals("waze://?ll=41.8902100,12.4922300&navigate=yes", link(Navigator.WAZE))
        assertEquals("https://share.here.com/r/mylocation/41.8902100,12.4922300?m=d", link(Navigator.HERE_WEGO))
        assertEquals("geo:41.8902100,12.4922300?q=41.8902100,12.4922300", link(Navigator.OTHER))
    }

    /** Never 1e-07, and the sign stays when the whole part is zero. */
    @Test
    fun smallAndNegativeNumbersAreWrittenInFull() {
        assertEquals("google.navigation:q=0.0000001,-0.5000000", Navigator.GOOGLE_MAPS.directions(1, -5_000_000))
        assertEquals("google.navigation:q=-90.0000000,-180.0000000", Navigator.GOOGLE_MAPS.directions(-900_000_000, -1_800_000_000))
    }
}
