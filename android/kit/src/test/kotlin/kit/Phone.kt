package kit

import message.Identity
import message.Position
import java.io.File
import java.nio.file.Files
import java.time.Instant
import kotlin.test.assertIs

/** Like the real vault, with the problems that a test asks for. */
class MemoryVault : SecretVault {
    @Volatile var data: ByteArray? = null
    @Volatile var isLocked = false
    @Volatile var refusesWrites = false

    override fun read(): ByteArray? {
        if (isLocked) throw VaultException("locked")
        return data
    }

    override fun write(data: ByteArray) {
        if (isLocked || refusesWrites) throw VaultException("refused")
        this.data = data
    }

    override fun delete() {
        data = null
    }
}

/** A vault, a folder and a clock that belong to one test. */
class Phone : AutoCloseable {
    val folder: File = Files.createTempDirectory("phone").toFile()
    val vault = MemoryVault()
    val previous = MemoryVault()
    @Volatile var now = 1_000_000L

    val peopleFile get() = File(folder, "people.json")

    /** The same phone after the app was closed and opened again. */
    fun launch() = AccountStore(vault, previous, PeopleStore(folder)) { now }

    override fun close() {
        folder.setWritable(true)
        folder.deleteRecursively()
    }
}

val testServer = ServerAddress.parse("https://example.org")!!

fun somebody(name: String = "Marco", platform: Platform = Platform.IOS) =
    PersonCard.of(Identity.create().contact, name, platform)!!

fun ready(store: AccountStore): Account = assertIs<AccountState.Ready>(store.load()).account

fun position(counter: Long, fixedAt: Long = 100, sentAt: Long = 100, isMoving: Boolean = false) = Position(
    isMoving = isMoving, battery = 70, counter = counter, fixedAt = fixedAt, sentAt = sentAt,
    latE7 = 1, lonE7 = 2, accuracyM = 30,
)

val someTime: Instant = Instant.ofEpochSecond(50)
