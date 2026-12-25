package kit

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import message.DeviceId
import message.Identity
import java.io.IOException

/** This phone, as known to one server. */
data class Account(
    val identity: Identity,
    val token: Secret,
    val server: ServerAddress,
    val name: String,
    val isRegistered: Boolean = false,
    /** How the others see me. Null: with my initial. */
    val figure: Figure? = null,
    /** The last number given to a request or a message. */
    val counter: Long = 0,
)

sealed interface AccountState {
    data class Ready(val account: Account) : AccountState

    /** [startsOver]: something was here and could not be used, so the shares of before are gone. */
    data class New(val startsOver: Boolean) : AccountState

    /** Nothing can be read yet. */
    data object Locked : AccountState
}

/**
 * Identity, token and counter live in one item of the vault: losing only one of
 * them would make this phone unreadable for the others.
 *
 * [old] keeps the accounts that are no longer used, until their server has deleted them.
 */
class AccountStore(
    private val vault: SecretVault,
    private val old: SecretVault,
    val people: PeopleStore,
    private val milliseconds: () -> Long = System::currentTimeMillis,
) {
    /** The file can come back from a copy: the account is good only when both are there and belong together. */
    @Synchronized
    fun load(): AccountState {
        val data = try {
            vault.read()
        } catch (_: IOException) {
            return AccountState.Locked
        }
        val account = data?.let(::decode)
        val contents = people.open()
        if (contents == PeopleStore.Contents.Locked) return AccountState.Locked
        if (account != null && contents == PeopleStore.Contents.Ready(account.identity.id)) return AccountState.Ready(account)
        try {
            // The others would keep seeing a phone that no longer answers.
            if (account != null && account.isRegistered) keep(account)
            discard()
        } catch (_: IOException) {
            return AccountState.Locked
        }
        return AccountState.New(startsOver = data != null || contents != PeopleStore.Contents.Missing)
    }

    /** The accounts of before, which their server may still know. */
    internal val previous: List<Account>
        @Synchronized get() = try {
            readPrevious()
        } catch (_: IOException) {
            emptyList()
        }

    @Synchronized
    internal fun forgetPrevious(id: DeviceId) {
        try {
            val left = readPrevious().filter { it.identity.id != id }
            if (left.isEmpty()) old.delete() else writePrevious(left)
        } catch (_: IOException) {
            // It is deleted again next time: the server does not mind.
        }
    }

    /**
     * The people file comes first: a vault without it means a new installation.
     *
     * @throws IOException when it cannot be stored.
     */
    @Synchronized
    fun create(server: ServerAddress, name: String): Account {
        check(vault.read() == null) { "There is already an account" }
        val account = Account(Identity.create(), Secret.random(), server, name)
        people.start(account.identity.id)
        write(account)
        return account
    }

    /** @throws IOException when it cannot be stored. */
    @Synchronized
    fun change(change: (Account) -> Account) = write(change(current()))

    /**
     * A number higher than every earlier one, already stored when it is returned.
     * [after] is what the server reports after refusing a lower number.
     *
     * @throws IOException when it cannot be stored.
     */
    @Synchronized
    fun nextOrder(after: Long = 0): Long {
        val account = current()
        val next = maxOf(account.counter + 1, after + 1, milliseconds())
        write(account.copy(counter = next))
        return next
    }

    /** Empties this phone at once. The server is told by `Pairing.deletePrevious`. */
    @Synchronized
    fun retire() {
        vault.read()?.let(::decode)?.takeIf { it.isRegistered }?.let(::keep)
        discard()
    }

    @Synchronized
    fun erase() = discard()

    private fun current(): Account = vault.read()?.let(::decode) ?: throw IOException("There is no account")

    private fun write(account: Account) = vault.write(Json.encodeToString(StoredAccount(account)).toByteArray())

    private fun discard() {
        vault.delete()
        people.erase()
    }

    private fun keep(account: Account) = writePrevious(readPrevious().filter { it.identity.id != account.identity.id } + account)

    private fun readPrevious(): List<Account> = old.read()?.let { data ->
        decoded { Json.decodeFromString<List<StoredAccount>>(data.decodeToString()).map { it.toAccount() } }
    }.orEmpty()

    private fun writePrevious(accounts: List<Account>) =
        old.write(Json.encodeToString(accounts.map(::StoredAccount)).toByteArray())

    private fun decode(data: ByteArray): Account? =
        decoded { Json.decodeFromString<StoredAccount>(data.decodeToString()).toAccount() }

    private fun <T> decoded(work: () -> T): T? = try {
        work()
    } catch (_: IllegalArgumentException) {
        null
    }

    @Serializable
    private class StoredAccount(
        val id: String, val publicKey: String, val secretKey: String, val token: String, val server: String,
        val name: String, val isRegistered: Boolean, val figure: Int?, val counter: Long,
    ) {
        constructor(account: Account) : this(
            account.identity.id.hex, account.identity.publicKey.toHexString(), account.identity.secretKey.toHexString(),
            account.token.hex, account.server.text, account.name, account.isRegistered, account.figure?.number, account.counter,
        )

        fun toAccount() = Account(
            Identity(id.toDeviceId(), publicKey.hexToByteArray(), secretKey.hexToByteArray()),
            requireNotNull(Secret.fromHex(token)), requireNotNull(ServerAddress.parse(server)),
            name, isRegistered, figure?.let(Figure::of), counter,
        )
    }
}
