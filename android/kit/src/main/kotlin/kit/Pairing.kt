package kit

import message.DeviceId
import java.io.IOException
import java.time.Duration
import java.time.Instant
import java.time.temporal.ChronoUnit

sealed class PairingProblem(name: String) : Exception(name, null, false, false) {
    data class Code(val error: PairingError) : PairingProblem(error.code)

    /** The code shown by this same phone. */
    data object OwnCode : PairingProblem("own code")
    data object OtherServer : PairingProblem("other server")
    data object AlreadyRegistered : PairingProblem("already registered")

    /** The code of a person, read by a phone that the server does not know and without an invite. */
    data object NeedsInvite : PairingProblem("needs an invite")
    data object InviteExpired : PairingProblem("invite expired")

    /** The same phone with another key. It never happens by itself: the old one must be removed first. */
    data class KeyChanged(val name: String) : PairingProblem("key changed")

    /** The other phone is no longer on the server. */
    data object UnknownPhone : PairingProblem("unknown phone")

    /** The server no longer knows this phone: a new invite is needed. */
    data object NotRegistered : PairingProblem("not registered")
    data class Server(val error: ServerError) : PairingProblem("server")

    /** The storage of the phone does not answer. */
    data object Storage : PairingProblem("storage")
}

sealed interface Scanned {
    /** This phone is the first one of its server. */
    data object Registered : Scanned

    /** [sameName] is somebody already here under the same name, perhaps with their old phone. */
    data class Someone(val card: PersonCard, val isKnown: Boolean, val sameName: Person?) : Scanned
}

/** Pairs phones in person: read the other code, agree, show one's own. Every call throws a [PairingProblem]. */
class Pairing(private val accounts: AccountStore, private val transport: Transport = Network) {
    /** Reads a code and, when this phone is new, registers it. Nothing is shared yet. */
    suspend fun scan(text: String, myName: String): Scanned {
        val code = try {
            PairingCode.parse(text)
        } catch (e: PairingCodeException) {
            throw PairingProblem.Code(e.error)
        }
        val known = account()
        return when (code) {
            is PairingCode.First -> {
                if (known?.isRegistered == true) throw PairingProblem.AlreadyRegistered
                register(known, code.server, code.invite, myName)
                Scanned.Registered
            }
            is PairingCode.Someone -> {
                val contact = code.card.contact
                if (contact.id == known?.identity?.id) throw PairingProblem.OwnCode
                if (known?.isRegistered != true) {
                    register(known, code.server, code.invite ?: throw PairingProblem.NeedsInvite, myName)
                } else if (known.server != code.server) {
                    throw PairingProblem.OtherServer
                }
                val found = accounts.people[contact.id]
                if (found != null && found.card.contact != contact) throw PairingProblem.KeyChanged(found.card.name)
                val sameName = accounts.people.all.firstOrNull {
                    it.id != contact.id && it.card.name.equals(code.card.name, ignoreCase = true)
                }
                Scanned.Someone(code.card, isKnown = found != null, sameName)
            }
        }
    }

    /**
     * Agrees to share with somebody whose code was just read. [replacing] is
     * their old phone. True when they have agreed too.
     */
    suspend fun confirm(card: PersonCard, replacing: DeviceId? = null): Boolean {
        val account = registered()
        val id = card.contact.id
        if (replacing != null) revoke(replacing)
        // An earlier goodbye must reach the server first, or it would undo this.
        finishRevocations()

        val active = server(account) { it.confirm(id) }
        stored {
            val before = accounts.people[id]
            val status = if (active) before?.status ?: PeerStatus(SharingState.ACTIVE, since = 0) else null
            val now = Instant.now().truncatedTo(ChronoUnit.MILLIS)
            // They had agreed and then stopped: the time starts again. During my own pause only this answer tells.
            val wasInterrupted = before != null && before.hasAgreed && (before.status == null || !active)
            val person = before?.copy(card = card, since = if (wasInterrupted) now else before.since, status = status, hasAgreed = active)
                ?: Person(card, now, status = status, hasAgreed = active)
            accounts.people.put(person)
        }
        return active
    }

    /** The code to show, with a new invite inside. */
    suspend fun myCode(): PairingCode.Someone {
        val account = registered()
        val invite = server(account) { it.newInvite() }
        val card = PersonCard.of(account.identity.contact, account.name, Platform.ANDROID) ?: throw PairingProblem.Storage
        return PairingCode.Someone(account.server, invite, card)
    }

    /**
     * True when both of us have confirmed. The positions say it too, but not while
     * this phone is paused or without the permission.
     */
    suspend fun hasAgreed(id: DeviceId): Boolean =
        server(registered()) { it.shares() }.any { it.id == id && it.confirmedByMe && it.confirmedByPeer }

    /**
     * From this moment nothing more is sent to them. They can still see the last
     * position until [finishRevocations] succeeds.
     */
    fun leave(id: DeviceId) = stored { accounts.people.revoke(id) }

    suspend fun revoke(id: DeviceId) {
        leave(id)
        finishRevocations()
    }

    /** Tells the server about everybody removed so far. */
    suspend fun finishRevocations() {
        // Loading the account also opens the people file.
        val account = account() ?: return
        val waiting = accounts.people.revoked
        if (waiting.isEmpty()) return
        if (!account.isRegistered) throw PairingProblem.NotRegistered
        for (id in waiting) {
            try {
                server(account) { it.removeShare(id) }
            } catch (_: PairingProblem.UnknownPhone) {
                // Already gone.
            }
            stored { accounts.people.forget(id) }
        }
    }

    /** A server may still know a phone that is no longer used, and its last positions. */
    val hasPrevious get() = accounts.previous.isNotEmpty()

    /**
     * A phone installed again is somebody new for the server: the old one is
     * deleted there, as soon as the server answers. It never fails: it tries again another time.
     */
    suspend fun deletePrevious() {
        for (account in accounts.previous) {
            try {
                ServerClient(account.server, account.token, transport).deleteDevice()
            } catch (_: ServerError.Unauthorized) {
                // Already gone.
            } catch (_: ServerError) {
                continue
            }
            accounts.forgetPrevious(account.identity.id)
        }
    }

    // MARK: Steps

    private fun account(): Account? = when (val state = accounts.load()) {
        is AccountState.Ready -> state.account
        is AccountState.New -> null
        AccountState.Locked -> throw PairingProblem.Storage
    }

    private fun registered(): Account = account()?.takeIf { it.isRegistered } ?: throw PairingProblem.NotRegistered

    /**
     * Identity and token are stored before the request and stay the same when it
     * is repeated: the server then recognises a registration whose answer was lost.
     */
    private suspend fun register(known: Account?, address: ServerAddress, invite: Secret, name: String) {
        var account = known
        if (account != null && account.server != address) {
            // Never registered there, or forgotten by that server: nothing to keep.
            if (accounts.people.all.isNotEmpty()) throw PairingProblem.OtherServer
            stored { accounts.erase() }
            account = null
        }
        val mine = account ?: stored { accounts.create(address, name) }
        try {
            ServerClient(address, mine.token, transport).register(mine.identity.id, invite)
        } catch (_: ServerError.InvalidInvite) {
            throw PairingProblem.InviteExpired
        } catch (e: ServerError) {
            throw PairingProblem.Server(e)
        }
        stored { accounts.change { it.copy(isRegistered = true, name = name) } }
    }

    private suspend fun <T> server(account: Account, call: suspend (ServerClient) -> T): T = try {
        call(ServerClient(account.server, account.token, transport))
    } catch (_: ServerError.Unauthorized) {
        stored { accounts.change { it.copy(isRegistered = false) } }
        throw PairingProblem.NotRegistered
    } catch (_: ServerError.NotFound) {
        throw PairingProblem.UnknownPhone
    } catch (e: ServerError) {
        throw PairingProblem.Server(e)
    }

    private fun <T> stored(work: () -> T): T = try {
        work()
    } catch (_: IOException) {
        throw PairingProblem.Storage
    } catch (_: IllegalStateException) {
        // The people are not open: somebody erased them in the meantime.
        throw PairingProblem.Storage
    }

    companion object {
        /** How long the server keeps an invite. */
        val INVITE_LIFE: Duration = Duration.ofMinutes(10)
    }
}
