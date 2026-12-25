package kit

import engine.replaceWith
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.io.File
import java.io.IOException
import java.time.Instant

/**
 * Notices that the server has not answered for hours. It counts only the attempts made while the
 * phone has a network.
 */
class OutageWatch(folder: File) {
    @Serializable
    private data class Record(val sinceMs: Long, val lastMs: Long? = null, val attempts: Int = 0, val isTold: Boolean = false)

    private val file = File(folder, "outage.json")

    /** Returns when it began, if it is time to say so. It keeps returning it until [told]. */
    @Synchronized
    fun failed(now: Instant = Instant.now()): Instant? {
        val nowMs = now.toEpochMilli()
        var record = read()?.takeIf { it.sinceMs <= nowMs } ?: Record(nowMs)
        if (record.lastMs.let { it == null || nowMs - it >= COUNT_EVERY_MS }) {
            record = record.copy(attempts = record.attempts + 1, lastMs = nowMs)
            write(record)
        }
        val isLong = record.attempts >= ENOUGH && nowMs - record.sinceMs >= LONG_ENOUGH_MS
        return if (isLong && !record.isTold) Instant.ofEpochMilli(record.sinceMs) else null
    }

    @Synchronized
    fun told() {
        read()?.let { write(it.copy(isTold = true)) }
    }

    /** True when it ends an outage. */
    @Synchronized
    fun worked(): Boolean = file.delete()

    private fun read(): Record? = try {
        Json.decodeFromString<Record>(file.readText())
    } catch (_: IOException) {
        null
    } catch (_: IllegalArgumentException) {
        null
    }

    private fun write(record: Record) {
        try {
            file.replaceWith(Json.encodeToString(record).toByteArray())
        } catch (_: IOException) {
            // The next attempt writes it again.
        }
    }

    private companion object {
        const val LONG_ENOUGH_MS = 6 * 3_600_000L

        /** Fewer could all have met a bad network. */
        const val ENOUGH = 3

        /** With the app open there is an attempt every few seconds: together they count as one. */
        const val COUNT_EVERY_MS = 30 * 60_000L
    }
}

/** When the app asks again for the fingerprint. Times are of a clock that never goes back. */
object LockRule {
    private const val GRACE_MS = 60_000L

    /** Without the time it was left, the app has just started. */
    fun mustAsk(leftAtMs: Long?, nowMs: Long): Boolean = leftAtMs == null || nowMs - leftAtMs >= GRACE_MS
}
