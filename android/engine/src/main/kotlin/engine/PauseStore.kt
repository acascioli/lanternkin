package engine

import java.io.File

/** [PauseStore.UNTIL_RESUMED] means "until resumed", null means not paused. */
fun pauseActive(endMs: Long?, nowMs: Long): Boolean = endMs != null && nowMs < endMs

/** The pause outlives the process and a restart. A file that cannot be read counts as a pause. */
class PauseStore(folder: File) {
    private val file = File(folder, "pause")

    /** Milliseconds of the wall clock, or null when there is no pause. */
    val endMs: Long?
        @Synchronized get() = when {
            !file.exists() -> null
            else -> runCatching { file.readText().toLong() }.getOrDefault(UNTIL_RESUMED)
        }

    fun isActive(nowMs: Long) = pauseActive(endMs, nowMs)

    /** @throws java.io.IOException when the pause cannot be written: it must not be shown as started. */
    @Synchronized
    fun set(endMs: Long?) {
        if (endMs == null) {
            if (file.exists() && !file.delete()) throw java.io.IOException("The pause cannot be removed")
        } else {
            file.replaceWith(endMs.toString().toByteArray())
        }
    }

    companion object {
        const val UNTIL_RESUMED = Long.MAX_VALUE
    }
}
