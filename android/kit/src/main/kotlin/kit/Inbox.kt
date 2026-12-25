package kit

import engine.replaceWith
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import message.DeviceId
import message.Identity
import message.MessageError
import message.MessageException
import message.PositionMessage
import java.io.File
import java.io.IOException
import java.time.Instant
import java.time.temporal.ChronoUnit

/**
 * Reads the positions of the others and keeps the last good one of each.
 *
 * [clock] is in milliseconds, never goes back and counts while the phone sleeps.
 */
class Inbox(
    private val accounts: AccountStore,
    folder: File,
    private val transport: Transport = Network,
    private val date: () -> Instant = Instant::now,
    private val clock: () -> Long,
) {
    /** The time of the server, carried forward from the last answer. [clockMs] is only valid in the process that wrote it. */
    private class Anchor(val server: Long, val dateMs: Long, val clockMs: Long?)

    @Serializable
    private class StoredAnchor(val server: Long, val dateMs: Long)

    private val file = File(folder, "server-time.json")
    private var anchor: Anchor? = try {
        Json.decodeFromString<StoredAnchor>(file.readText()).let { Anchor(it.server, it.dateMs, clockMs = null) }
    } catch (_: IOException) {
        null
    } catch (_: IllegalArgumentException) {
        null
    }
    private val unreadable = mutableMapOf<DeviceId, MessageError>()

    /**
     * Returns what the server believes about this phone.
     *
     * @throws PairingProblem when nothing could be read.
     */
    suspend fun refresh(): PeerStatus {
        val account = (accounts.load() as? AccountState.Ready)?.account ?: throw PairingProblem.Storage
        if (!account.isRegistered) throw PairingProblem.NotRegistered
        // Measured before asking: a slow answer makes positions older, never newer.
        val askedMs = date().toEpochMilli()
        val askedClock = clock()
        val snapshot = try {
            ServerClient(account.server, account.token, transport).positions()
        } catch (_: ServerError.Unauthorized) {
            try {
                accounts.change { it.copy(isRegistered = false) }
            } catch (_: IOException) {
                // The server will say it again.
            }
            throw PairingProblem.NotRegistered
        } catch (e: ServerError) {
            throw PairingProblem.Server(e)
        }
        try {
            take(snapshot, account.identity, Anchor(snapshot.now, askedMs, askedClock))
        } catch (_: IOException) {
            throw PairingProblem.Storage
        } catch (_: IllegalStateException) {
            // The people are not open: somebody erased them in the meantime.
            throw PairingProblem.Storage
        }
        return snapshot.me
    }

    @Synchronized
    private fun take(snapshot: Snapshot, me: Identity, asked: Anchor) {
        // Two readings can overtake each other: the one asked last wins.
        val previous = anchor?.clockMs
        if (previous != null && previous > checkNotNull(asked.clockMs)) return
        anchor = asked
        try {
            // It holds times, never places.
            file.replaceWith(Json.encodeToString(StoredAnchor(asked.server, asked.dateMs)).toByteArray())
        } catch (_: IOException) {
            // Still true in this process.
        }
        // While this phone is paused the server does not say anything about the others.
        if (snapshot.me.state != SharingState.ACTIVE) return
        for (person in accounts.people.all) {
            val problem = update(person, snapshot.peers.firstOrNull { it.id == person.id }, me)
            if (problem == null) unreadable -= person.id else unreadable[person.id] = problem
        }
    }

    /** Returns what is wrong with the box, if anything. */
    private fun update(person: Person, peer: Snapshot.Peer?, me: Identity): MessageError? {
        // They had stopped, and agree again: the answer to the new pairing may have been lost.
        val agreesAgain = person.hasAgreed && person.status == null && peer != null
        var next = person.copy(
            since = if (agreesAgain) date().truncatedTo(ChronoUnit.MILLIS) else person.since,
            status = peer?.status, hasAgreed = person.hasAgreed || peer != null,
        )
        var problem: MessageError? = null
        if (peer != null && peer.status.state == SharingState.ACTIVE) {
            val last = person.last
            if (peer.box != null && peer.receivedAt != null) {
                try {
                    val position = PositionMessage.open(peer.box, person.card.contact, me, person.lastCounter)
                    next = next.copy(
                        last = Received(position, peer.receivedAt), lastCounter = position.counter, figureNumber = position.figure,
                    )
                } catch (e: MessageException) {
                    // Already read, usually. The old one stays, with its own age.
                    if (e.error != MessageError.REPLAYED) problem = e.error
                }
            } else if (last != null && peer.status.since >= last.receivedAt) {
                // They were paused in the meantime: that position is withdrawn.
                next = next.copy(last = null)
            }
        } else {
            next = next.copy(last = null)
        }
        if (next != person) {
            // Only what was read: the card may have changed in the meantime.
            accounts.people.change(person.id) {
                it.copy(
                    since = next.since, status = next.status, hasAgreed = next.hasAgreed, last = next.last,
                    lastCounter = next.lastCounter, figureNumber = next.figureNumber,
                )
            }
        }
        return problem
    }

    /** [MessageError.UNSUPPORTED] means that this app is too old to read them. */
    @Synchronized
    fun problemWith(id: DeviceId): MessageError? = unreadable[id]

    /** What to say about somebody now. */
    fun presence(person: Person): Presence {
        val now = date()
        val anchor = synchronized(this) { anchor } ?: return Presence.of(person, serverNow = null, now)
        val elapsedMs = anchor.clockMs?.let { clock() - it } ?: (now.toEpochMilli() - anchor.dateMs)
        // Less than nothing has passed: somebody moved the clock back. The phone itself corrects it by a few seconds.
        if (elapsedMs <= -60_000) return Presence.of(person, serverNow = null, now)
        val elapsed = maxOf(0, elapsedMs) / 1_000
        val isTooFar = anchor.server > Long.MAX_VALUE - elapsed
        return Presence.of(person, if (isTooFar) Long.MAX_VALUE else anchor.server + elapsed, now)
    }
}
