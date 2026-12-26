package kit

import message.Position
import java.time.Instant
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.pow
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

private val start: Instant = Instant.ofEpochSecond(1_800_000_000)

private fun after(seconds: Long): Instant = start.plusSeconds(seconds)

private fun Demo.person(name: String, at: Instant) = people(at).first { it.person.card.name == name }

private fun Demo.names(at: Instant) = people(at).map { it.person.card.name }

/** The same as on the iPhone. */
class DemoTest {
    private val demo = Demo(start)

    @Test
    fun showsWhoIsThereAndWhoIsSilent() {
        assertEquals(listOf("Emma", "Leo", "Nora"), demo.names(start))
        assertTrue(demo.person("Emma", start).presence.isLive)
        assertEquals(Presence.Live(after(-240)), demo.person("Leo", start).presence)
        // Hours old: it must not look like the place where she is now.
        assertEquals(Presence.Silent(after(-3 * 3_600)), demo.person("Nora", start).presence)
    }

    @Test
    fun somebodyWalksAndIsAlwaysOnTheMap() {
        // Six hours: back and forth many times.
        val places = (0L until 6 * 3_600 step 97).map { second ->
            val emma = demo.person("Emma", after(second))
            val position = emma.person.last!!.position
            assertTrue(emma.presence.isLive && position.isMoving)
            assertTrue(position.latE7 in 418_850_000..419_120_000 && position.lonE7 in 124_620_000..124_960_000)
            position.latE7
        }
        assertTrue(places.toSet().size > 50)
    }

    @Test
    fun theWalkHasNoJumps() {
        var before: Position? = null
        for (second in 0L until 2 * 3_600 step 10) {
            val now = demo.person("Emma", after(second)).person.last!!.position
            // 20 m in 10 seconds is already running.
            before?.let { assertTrue(abs(now.latE7 - it.latE7) < 1_800) }
            before = now
        }
    }

    @Test
    fun whoeverIsAskedAnswersAfterAMoment() {
        val leo = demo.person("Leo", start).person
        val now = after(60)
        val asking = Asking().begin().took(demo.ask(leo.id, now), isAlert = false, leo.last, serverNow = now.epochSecond, now)
        assertEquals(Asking.Step.Waiting(now), asking.step(now))
        assertFalse(asking.isAnsweredBy(demo.person("Leo", after(61)).person.last))

        val later = demo.person("Leo", after(65))
        assertTrue(asking.isAnsweredBy(later.person.last))
        assertEquals(Presence.Live(now + Demo.ANSWERS_AFTER), later.presence)
    }

    @Test
    fun theSilentPhoneDoesNotAnswer() {
        val nora = demo.person("Nora", start).person
        val asking = Asking().begin().took(demo.ask(nora.id, start), isAlert = false, nora.last, serverNow = start.epochSecond, start)
        val later = demo.person("Nora", after(180))
        assertFalse(asking.isAnsweredBy(later.person.last))
        assertEquals(Asking.Step.Unanswered(start), asking.step(after(180)))
        assertEquals(Presence.Silent(after(-3 * 3_600)), later.presence)
    }

    @Test
    fun whoeverIsRemovedLeaves() {
        demo.leave(demo.person("Leo", start).person.id)
        assertEquals(listOf("Emma", "Nora"), demo.names(after(60)))
    }

    /** Beyond the piece of map inside the app there would be nothing to see. */
    @Test
    fun theScreenNeverLeavesTheMap() {
        for ((width, height) in listOf(360.0 to 640.0, 411.0 to 914.0, 914.0 to 411.0, 1_280.0 to 800.0)) {
            for (zoom in listOf(DemoMap.widest(width, height), 13.2, 14.0, 16.5, 18.0)) {
                val reach = DemoMap.reach(zoom, width, height)
                // Mercator squeezes the south and stretches the north: by this little it does not matter.
                val degrees = 360 / (512 * 2.0.pow(zoom))
                val (halfWidth, halfHeight) = width / 2 * degrees to height / 2 * degrees * cos(41.9 * PI / 180)
                assertTrue(reach.west - halfWidth > 12.3925 && reach.east + halfWidth < 12.5690, "$width x $height, $zoom: $reach")
                assertTrue(reach.south - halfHeight > 41.8365 && reach.north + halfHeight < 41.9690, "$width x $height, $zoom: $reach")
                assertTrue(reach.west <= reach.east && reach.south <= reach.north)
            }
        }
    }

    @Test
    fun everybodyIsWithinReachFromClose() {
        val reach = DemoMap.reach(zoom = 15.0, width = 411.0, height = 914.0)
        for (second in listOf(0L, 740L, 1_880L)) {
            for (member in demo.people(after(second))) {
                val position = member.person.last!!.position
                assertTrue(position.latE7 / 1e7 in reach.south..reach.north && position.lonE7 / 1e7 in reach.west..reach.east)
            }
        }
    }

    /** No code can bring the app to the map inside it, or anywhere that is not a server. */
    @Test
    fun theMapOfTheDemonstrationIsNotAServer() = assertEquals(null, ServerAddress.parse(ServerAddress.DEMO.text))
}
