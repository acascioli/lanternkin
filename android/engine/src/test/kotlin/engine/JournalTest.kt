package engine

import java.io.File
import java.nio.file.Files
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

private const val HOUR = 3_600_000L

class JournalTest {
    private val folder: File = Files.createTempDirectory("journal").toFile()
    private var now = 1_000L
    private val journal = Journal(folder) { now }

    @AfterTest
    fun clean() {
        folder.deleteRecursively()
    }

    private fun record(type: String, vararg detail: Pair<DetailKey, String>) =
        journal.record(type, EngineState.STILL, 50, false, *detail)

    @Test
    fun writesOneJsonLinePerEntry() {
        journal.record(
            "send", EngineState.MOVING, 81, false,
            DetailKey.REASON to "DEPARTURE", DetailKey.OK to "true", DetailKey.MS to "412",
        )
        assertEquals(
            """{"at":1000,"type":"send","state":"MOVING","battery":81,"charging":false,""" +
                """"detail":{"reason":"DEPARTURE","ok":"true","ms":"412"}}""" + "\n",
            journal.export().readText(),
        )
    }

    @Test
    fun neverContainsCoordinates() {
        record("error", DetailKey.MESSAGE to "at 12.345678, -9.876543")
        record("fix", DetailKey.SOURCE to "GPS", DetailKey.ACCURACY to "12.5")
        val text = journal.export().readText()
        assertFalse("12.345678" in text)
        assertFalse("9.876543" in text)
        assertTrue(""""accuracy":"12.5"""" in text)
        assertTrue(DetailKey.entries.none { it.name.startsWith("LAT") || it.name.startsWith("LON") })
    }

    @Test
    fun escapesText() {
        record("error", DetailKey.MESSAGE to "a \"b\"\\\n\u0001")
        assertTrue("""a \"b\"\\\n\u0001""" in journal.export().readText())
    }

    @Test
    fun dropsEntriesOlderThan72Hours() {
        record("check")
        now += 72 * HOUR
        record("motion")
        now += 1
        val lines = journal.export().readLines()
        assertEquals(1, lines.size)
        assertTrue("motion" in lines.single())
    }

    @Test
    fun doesNotGrowForever() {
        repeat(100) {
            record("check")
            now += HOUR
        }
        assertTrue(folder.resolve("journal.jsonl").readLines().size <= 74)
    }

    /** A full disk must not stop the engine. */
    @Test
    fun keepsLinesWhileTheFileCannotBeWritten() {
        folder.deleteRecursively()
        record("wake")
        folder.mkdirs()
        record("fix")
        assertEquals(2, journal.export().readLines().size)
    }

    @Test
    fun anErasedDiaryStartsAgain() {
        record("before")
        journal.erase()
        record("after")
        val text = journal.export().readText()
        assertFalse("before" in text)
        assertTrue("after" in text)
    }
}
