package engine

import java.io.File
import java.io.IOException

/** The only details the diary accepts. There is no key for a position. */
enum class DetailKey { SOURCE, ACCURACY, REASON, OK, MS, MESSAGE, CAUSE, AGE }

private const val KEEP_MS = 72 * 3_600_000L
private const val PRUNE_EVERY_MS = 3_600_000L
private val COORDINATE_LIKE = Regex("""\d+[.,]\d{4,}""")
private val TIMESTAMP = Regex("""^\{"at":(\d+),""")

/** Local diary of what the engine did. It never contains coordinates, and never stops who writes in it. */
class Journal(folder: File, private val clock: () -> Long) {
    private val file = File(folder, "journal.jsonl")

    /** Lines not on disk yet, for example because it is full. */
    private val waiting = StringBuilder()
    private var lastPruneMs: Long? = null

    @Synchronized
    fun record(type: String, state: EngineState, batteryPct: Int, charging: Boolean, vararg detail: Pair<DetailKey, String>) {
        val now = clock()
        val fields = detail.joinToString(",") { (key, value) -> "${quote(key.name.lowercase())}:${quote(mask(value))}" }
        waiting.append(
            """{"at":$now,"type":${quote(type)},"state":"$state","battery":$batteryPct,""" +
                """"charging":$charging,"detail":{$fields}}""" + "\n",
        )
        if (waiting.length > MAX_WAITING) waiting.delete(0, waiting.indexOf("\n", waiting.length - MAX_WAITING) + 1)
        if (lastPruneMs.let { it == null || now - it >= PRUNE_EVERY_MS }) prune(now)
        flush()
    }

    /** The diary file, holding the last 72 hours. */
    @Synchronized
    fun export(): File {
        flush()
        prune(clock())
        return file
    }

    @Synchronized
    fun erase() {
        waiting.clear()
        file.delete()
    }

    private fun flush() {
        try {
            file.appendText(waiting.toString())
            waiting.clear()
        } catch (_: IOException) {
            // Kept in memory: the next line tries again.
        }
    }

    private fun prune(now: Long) {
        try {
            if (file.exists()) {
                val fresh = file.readLines().filter { line ->
                    val at = TIMESTAMP.find(line)?.groupValues?.get(1)?.toLongOrNull()
                    at != null && now - at <= KEEP_MS
                }
                file.replaceWith(fresh.joinToString("") { "$it\n" }.toByteArray())
            }
            lastPruneMs = now
        } catch (_: IOException) {
            // Tried again at the next line.
        }
    }

    private companion object {
        const val MAX_WAITING = 64 * 1024
    }
}

/** Hides any number precise enough to be a coordinate. */
private fun mask(text: String) = COORDINATE_LIKE.replace(text, "#")

private fun quote(text: String) = buildString {
    append('"')
    for (c in text) {
        when {
            c == '"' -> append("\\\"")
            c == '\\' -> append("\\\\")
            c == '\n' -> append("\\n")
            c < ' ' -> append("\\u%04x".format(c.code))
            else -> append(c)
        }
    }
    append('"')
}
