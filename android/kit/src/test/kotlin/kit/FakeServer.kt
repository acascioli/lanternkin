package kit

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import java.io.IOException
import java.net.URI
import java.util.concurrent.CopyOnWriteArrayList

/** Answers with what the test prepared, and remembers the requests. */
class FakeServer : Transport {
    class Seen(val call: String, val token: String?, val body: String) {
        val json: JsonObject get() = if (body.isEmpty()) JsonObject(emptyMap()) else Json.parseToJsonElement(body).jsonObject
        override fun toString() = call
    }

    sealed interface Reply {
        data class Status(val status: Int, val body: String) : Reply

        /** The request arrives and the answer is lost. */
        data object Lost : Reply
    }

    val requests = CopyOnWriteArrayList<Seen>()
    val calls get() = requests.map { it.call }

    /** Answers by "METHOD path"; the last one of a list is repeated. */
    private val answers = mutableMapOf<String, ArrayDeque<Reply>>()

    @Volatile var isOffline = false

    /** Runs while a request is travelling. */
    @Volatile var whileTravelling: (suspend (Seen) -> Unit)? = null

    fun forget() = requests.clear()

    @Synchronized
    fun answer(call: String, vararg replies: Reply) {
        answers[call] = ArrayDeque(replies.toList())
    }

    override suspend fun send(request: Request): Answer {
        val seen = Seen("${request.method} ${URI(request.url).path}", request.token, request.body?.decodeToString().orEmpty())
        whileTravelling?.invoke(seen)
        if (isOffline) throw IOException("offline")
        return when (val reply = next(seen)) {
            is Reply.Status -> Answer(reply.status, reply.body.toByteArray())
            Reply.Lost -> throw IOException("lost")
        }
    }

    @Synchronized
    private fun next(seen: Seen): Reply {
        requests += seen
        val prepared = answers[seen.call] ?: return usual(seen.call)
        return if (prepared.size > 1) prepared.removeFirst() else prepared.first()
    }

    private fun usual(call: String) = when {
        call == "POST /v1/devices" -> reply(201, "")
        call == "POST /v1/invites" -> reply(201, """{"invite":"${"ab".repeat(32)}","expiresAt":600}""")
        call == "PUT /v1/positions" -> reply(200, """{"notShared":[]}""")
        call.endsWith("/confirm") -> reply(200, """{"active":true}""")
        else -> OK
    }

    companion object {
        val OK = Reply.Status(204, "")
        fun reply(status: Int, body: String) = Reply.Status(status, body)
        fun problem(status: Int, code: String) = Reply.Status(status, """{"error":"$code"}""")
    }
}

fun json(text: String) = Json.parseToJsonElement(text)
