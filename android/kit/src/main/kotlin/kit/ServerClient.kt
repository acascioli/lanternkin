package kit

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import message.DeviceId
import java.io.IOException
import java.util.Base64

/** Without a stack trace: these are answers, not accidents. */
sealed class ServerError(name: String) : Exception(name, null, false, false) {
    /** No network, no answer in time, or a connection that cannot be trusted. */
    data object Unreachable : ServerError("unreachable")
    data object Unauthorized : ServerError("unauthorized")
    data object InvalidInvite : ServerError("invalid_invite")
    data object NotFound : ServerError("not_found")
    data object DeviceExists : ServerError("device_exists")
    data class OutOfOrder(val last: Long) : ServerError("out_of_order")
    data object NotActive : ServerError("not_active")

    /** The server is there but does not work, or answers something else than the contract. */
    data object Broken : ServerError("broken")

    /** The request itself is wrong: repeating it cannot help. */
    data class Refused(val reason: String) : ServerError(reason)

    /** The server does not answer, or does not work. Any other error is an answer. */
    val meansStopped get() = this == Unreachable || this == Broken
}

/** What this phone declares about itself. */
sealed interface DeclaredStatus {
    data object Active : DeclaredStatus

    /** Without seconds the pause has no end. */
    data class Paused(val seconds: Long?) : DeclaredStatus
    data object Blocked : DeclaredStatus
}

data class Share(val id: DeviceId, val confirmedByMe: Boolean, val confirmedByPeer: Boolean)

/** One answer of `GET /v1/positions`. All times are Unix seconds of the server. */
class Snapshot(val now: Long, val me: PeerStatus, val peers: List<Peer>) {
    class Peer(val id: DeviceId, val status: PeerStatus, val box: ByteArray?, val receivedAt: Long?)
}

/** What the server did with the request for a fresh position of one person. */
data class AskAnswer(
    val id: DeviceId,
    val result: Result,
    /** When the last request left, by the clock of the server. */
    val askedAt: Long?,
) {
    enum class Result {
        /** Handed to who wakes that phone, not yet to the phone. */
        SENT,

        /** Somebody asked a short while ago: that request still counts. */
        RECENT,
        UNAVAILABLE,
        FAILED,
    }
}

class AskAnswers(val now: Long, val asks: List<AskAnswer>)

/** The calls of protocol/README.md, section 2. Every one throws a [ServerError] when it does not succeed. */
class ServerClient(private val server: ServerAddress, private val token: Secret, private val transport: Transport = Network) {
    suspend fun register(id: DeviceId, invite: Secret) {
        call("POST", "devices", body(RegisterBody(invite.hex, id.hex, token.hex)), isOpen = true)
    }

    suspend fun deleteDevice() {
        call("DELETE", "devices/me")
    }

    suspend fun newInvite(): Secret = read<InviteAnswer, _>(call("POST", "invites")) { Secret.fromHex(it.invite) }

    suspend fun shares(): List<Share> = read<SharesAnswer, _>(call("GET", "shares")) { answer ->
        answer.shares.map { Share(it.id.toDeviceId(), it.confirmedByMe, it.confirmedByPeer) }
    }

    /** True when the other phone has confirmed too. */
    suspend fun confirm(id: DeviceId): Boolean = read<ConfirmAnswer, _>(call("POST", "shares/${id.hex}/confirm")) { it.active }

    suspend fun removeShare(id: DeviceId) {
        call("DELETE", "shares/${id.hex}")
    }

    suspend fun declare(status: DeclaredStatus, order: Long) {
        val body = when (status) {
            DeclaredStatus.Active -> StatusBody(order, SharingState.ACTIVE.code)
            is DeclaredStatus.Paused -> StatusBody(order, SharingState.PAUSED.code, status.seconds)
            DeclaredStatus.Blocked -> StatusBody(order, SharingState.BLOCKED.code)
        }
        call("PUT", "status", body(body))
    }

    /** Returns the phones that do not share with this one: their boxes were not kept. */
    suspend fun send(boxes: Map<DeviceId, ByteArray>, order: Long): Set<DeviceId> {
        val items = boxes.map { (id, box) -> BoxItem(id.hex, Base64.getEncoder().encodeToString(box)) }
        return read<SendAnswer, _>(call("PUT", "positions", body(SendBody(order, items)))) { answer ->
            answer.notShared.map { it.toDeviceId() }.toSet()
        }
    }

    suspend fun positions(): Snapshot = read<PositionsAnswer, _>(call("GET", "positions")) { answer ->
        Snapshot(
            answer.now, answer.self.toStatus(),
            answer.peers.map { peer ->
                val status = StatusItem(peer.state, peer.since, peer.until).toStatus()
                Snapshot.Peer(peer.id.toDeviceId(), status, peer.box?.let(Base64.getDecoder()::decode), peer.receivedAt)
            },
        )
    }

    /** Asks these phones for a fresh position, or shows a notification on them. */
    suspend fun ask(ids: List<DeviceId>, alert: Boolean): AskAnswers =
        read<AsksAnswer, _>(call("POST", "asks", body(AskBody(ids.map { it.hex }, alert)))) { answer ->
            AskAnswers(
                answer.now,
                answer.asks.map { item ->
                    val result = AskAnswer.Result.entries.firstOrNull { it.name.lowercase() == item.result }
                    AskAnswer(item.id.toDeviceId(), result ?: AskAnswer.Result.FAILED, item.askedAt)
                },
            )
        }

    /**
     * Whether this server can reach the other phones: not when it is an old one, or has no key of Apple. Asking
     * nobody is refused by those that can. Null without a clear answer.
     */
    suspend fun canAsk(): Boolean? = try {
        ask(emptyList(), alert = false)
        true
    } catch (_: ServerError.NotFound) {
        false
    } catch (_: ServerError.Refused) {
        true
    } catch (_: ServerError) {
        null
    }

    // MARK: One request

    private inline fun <reified T> body(value: T): ByteArray = Json.encodeToString(value).toByteArray()

    /** Whatever does not follow the contract is an error, never a half-read answer. */
    private inline fun <reified T, V : Any> read(data: ByteArray, value: (T) -> V?): V = try {
        value(lenient.decodeFromString<T>(data.decodeToString()))
    } catch (_: IllegalArgumentException) {
        null
    } ?: throw ServerError.Broken

    private suspend fun call(method: String, path: String, body: ByteArray? = null, isOpen: Boolean = false): ByteArray {
        val request = Request(method, "${server.text}/v1/$path", token.hex.takeUnless { isOpen }, body)
        val answer = try {
            transport.send(request)
        } catch (_: IOException) {
            throw ServerError.Unreachable
        }
        if (answer.status in 200..299) return answer.body
        throw error(answer)
    }

    private fun error(answer: Answer): ServerError {
        // Without a readable body it is not our server speaking, but Caddy or a network in between.
        if (answer.status !in 400..499) return ServerError.Broken
        val problem = try {
            lenient.decodeFromString<ProblemAnswer>(answer.body.decodeToString())
        } catch (_: IllegalArgumentException) {
            return ServerError.Broken
        }
        return when (problem.error) {
            "unauthorized" -> ServerError.Unauthorized
            "invalid_invite" -> ServerError.InvalidInvite
            "not_found" -> ServerError.NotFound
            "device_exists" -> ServerError.DeviceExists
            "out_of_order" -> problem.last?.takeIf { it in BELIEVABLE }?.let(ServerError::OutOfOrder) ?: ServerError.Broken
            "not_active" -> ServerError.NotActive
            else -> ServerError.Refused(problem.error)
        }
    }

    private companion object {
        /**
         * Numbers of requests are milliseconds since 1970, and 2^53 - 1 is the last that a server takes. This phone goes
         * on from the one it is told: a false one, near the end, would leave it without numbers for ever.
         */
        val BELIEVABLE = 0L..(1L shl 52)

        /** A newer server may say more than this app knows. */
        val lenient = Json { ignoreUnknownKeys = true }
    }

    // MARK: How it is written

    @Serializable private class RegisterBody(val invite: String, val id: String, val token: String)
    @Serializable private class StatusBody(val order: Long, val state: String, val seconds: Long? = null)
    @Serializable private class BoxItem(val to: String, val box: String)
    @Serializable private class SendBody(val order: Long, val positions: List<BoxItem>)
    @Serializable private class AskBody(val ids: List<String>, val alert: Boolean)

    @Serializable private class ProblemAnswer(val error: String, val last: Long? = null)
    @Serializable private class InviteAnswer(val invite: String)
    @Serializable private class ConfirmAnswer(val active: Boolean)
    @Serializable private class SendAnswer(val notShared: List<String>)
    @Serializable private class ShareItem(val id: String, val confirmedByMe: Boolean, val confirmedByPeer: Boolean)
    @Serializable private class SharesAnswer(val shares: List<ShareItem>)
    @Serializable private class AskItem(val id: String, val result: String, val askedAt: Long? = null)
    @Serializable private class AsksAnswer(val now: Long, val asks: List<AskItem>)

    @Serializable
    private class StatusItem(val state: String, val since: Long, val until: Long? = null) {
        fun toStatus() = PeerStatus(requireNotNull(SharingState.entries.firstOrNull { it.code == state }), since, until)
    }

    @Serializable
    private class PeerItem(
        val id: String, val state: String, val since: Long, val until: Long? = null,
        val box: String? = null, val receivedAt: Long? = null,
    )

    @Serializable private class PositionsAnswer(val now: Long, val self: StatusItem, val peers: List<PeerItem>)
}
