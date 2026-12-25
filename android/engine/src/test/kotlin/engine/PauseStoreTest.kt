package engine

import java.io.File
import java.nio.file.Files
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class PauseStoreTest {
    private val folder: File = Files.createTempDirectory("pause").toFile()

    @AfterTest
    fun clean() {
        folder.deleteRecursively()
    }

    @Test
    fun pauseExpiredWhilePhoneWasOff() {
        assertFalse(pauseActive(endMs = 1_000, nowMs = 2_000))
        assertFalse(pauseActive(endMs = 2_000, nowMs = 2_000))
        assertFalse(pauseActive(endMs = null, nowMs = 2_000))
        assertTrue(pauseActive(endMs = 2_001, nowMs = 2_000))
        assertTrue(pauseActive(endMs = PauseStore.UNTIL_RESUMED, nowMs = 2_000))
    }

    @Test
    fun pauseOutlivesTheProcess() {
        PauseStore(folder).set(5_000)
        assertEquals(5_000, PauseStore(folder).endMs)
        PauseStore(folder).set(null)
        assertNull(PauseStore(folder).endMs)
        PauseStore(folder).set(null)
    }

    @Test
    fun unreadablePauseCountsAsPaused() {
        File(folder, "pause").writeText("not a number")
        assertEquals(PauseStore.UNTIL_RESUMED, PauseStore(folder).endMs)
    }
}
