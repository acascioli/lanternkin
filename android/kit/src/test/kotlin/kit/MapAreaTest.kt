package kit

import kotlinx.coroutines.runBlocking
import java.io.IOException
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class MapAreaTest {
    private val phone = Phone()

    @AfterTest
    fun clean() = phone.close()

    private fun area(text: String) = MapArea.read(text.toByteArray())

    @Test
    fun readsTheBoxesOfTheServer() {
        val read = area("""{"boxes":[[-5.2,41.3,9.6,51.1],[8.4,41.3,9.7,43.1]]}""")
        assertEquals(listOf(MapArea.Box(-5.2, 41.3, 9.6, 51.1), MapArea.Box(8.4, 41.3, 9.7, 43.1)), read?.boxes)
    }

    /** Whatever is accepted here is written inside the style of the map. */
    @Test
    fun refusesWhatIsNotAnArea() {
        val wrong = listOf(
            "", "[]", "{}", """{"boxes":[]}""", """{"boxes":[[1,2,3]]}""", """{"boxes":[[1,2,3,4,5]]}""", """{"boxes":[["a",2,3,4]]}""",
            """{"boxes":[[9,41,8,43]]}""", """{"boxes":[[8,43,9,41]]}""", """{"boxes":[[8,41,8,43]]}""", """{"boxes":[[NaN,41,9,43]]}""",
            """{"boxes":[["NaN",41,9,43]]}""", """{"boxes":[[-181,41,9,43]]}""", """{"boxes":[[8,41,181,43]]}""",
            """{"boxes":[[8,-91,9,43]]}""", """{"boxes":[[8,41,9,91]]}""", """{"boxes":[[8,41,9,43],[9,41,8,43]]}""",
        )
        for (text in wrong) assertNull(area(text), text)
    }

    @Test
    fun refusesTooManyBoxes() {
        fun boxes(count: Int) = """{"boxes":[${List(count) { "[8,41,9,43]" }.joinToString(",")}]}"""
        assertNotNull(area(boxes(20)))
        assertNull(area(boxes(21)))
    }

    @Test
    fun isWrittenInTheStyle() {
        val read = area("""{"boxes":[[-5,41,9,51],[8,40,10,43.5]]}""")!!
        assertEquals(
            """{"bounds":[-5.0,40.0,10.0,51.0],"a":[""" +
                """[[[-5.0,41.0],[9.0,41.0],[9.0,51.0],[-5.0,51.0],[-5.0,41.0]]],""" +
                """[[[8.0,40.0],[10.0,40.0],[10.0,43.5],[8.0,43.5],[8.0,40.0]]]]}""",
            read.writtenIn("""{"bounds":"{bounds}","a":"{area}"}"""),
        )
    }

    /** Before anybody is on the map, the first box fills the screen of a phone. */
    @Test
    fun opensOnTheFirstBox() {
        assertEquals(12.6, MapArea.ITALY.start.center.lon, 0.01)
        assertTrue(MapArea.ITALY.start.center.lat in 41.0..42.5)
        assertTrue(MapArea.ITALY.start.zoom in 4.2..5.0)
        val man = area("""{"boxes":[[-4.9,54,-4.2,54.5],[-180,-85,180,85]]}""")!!.start
        assertEquals(-4.55, man.center.lon, 0.01)
        assertTrue(man.zoom in 8.0..9.5)
        assertTrue(area("""{"boxes":[[-180,-85,180,85]]}""")!!.start.zoom in 0.0..1.0)
        // A narrow and tall one is seen whole too.
        assertTrue(area("""{"boxes":[[-76,-56,-66,-17]]}""")!!.start.zoom in 2.0..3.6)
    }

    // Asking the server

    private fun asked(status: Int, body: String = "") = runBlocking {
        MapArea.askedOf(testServer) { request ->
            assertEquals("GET https://example.org/maps/area.json", "${request.method} ${request.url}")
            // The maps are open: the token has nothing to do there.
            assertNull(request.token)
            Answer(status, body.toByteArray())
        }
    }

    @Test
    fun asksTheServer() = assertEquals(8.4, asked(200, """{"boxes":[[8.4,41.3,9.7,43.1]]}""")?.boxes?.first()?.west)

    /** Servers installed before there was a choice only have Italy. */
    @Test
    fun anOlderServerHasItaly() = assertEquals(MapArea.ITALY, asked(404))

    @Test
    fun withoutAnAnswerNothingChanges() {
        assertNull(asked(502))
        assertNull(asked(200, "<html>"))
        assertNull(runBlocking { MapArea.askedOf(testServer) { throw IOException("offline") } })
    }

    // Kept

    @Test
    fun isRememberedForItsServerOnly() {
        val store = MapAreaStore(phone.folder)
        assertNull(store.area(testServer))
        val read = area("""{"boxes":[[8.4,41.3,9.7,43.1]]}""")!!
        store.keep(read, testServer)
        assertEquals(read, MapAreaStore(phone.folder).area(testServer))
        assertNull(store.area(ServerAddress.parse("https://example.com")!!))
        store.erase()
        assertNull(store.area(testServer))
    }
}
