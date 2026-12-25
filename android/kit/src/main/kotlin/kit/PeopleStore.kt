package kit

import engine.replaceWith
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import message.Contact
import message.DeviceId
import message.Position
import java.io.File
import java.io.IOException
import java.text.Collator
import java.time.Instant

/** The last position accepted from somebody. [receivedAt] is in Unix seconds, by the clock of the server. */
data class Received(val position: Position, val receivedAt: Long)

@Serializable
enum class SharingState(val code: String) { ACTIVE("active"), PAUSED("paused"), BLOCKED("blocked") }

/** What a phone declared about itself. Times are Unix seconds of the server. */
@Serializable
data class PeerStatus(val state: SharingState, val since: Long, val until: Long? = null)

data class Person(
    val card: PersonCard,
    val since: Instant,
    /** Stays when the position is forgotten, so that an old one cannot come back. */
    val lastCounter: Long = -1,
    val last: Received? = null,
    /** From their last message. It stays when the position is withdrawn. */
    val figureNumber: Int? = null,
    /** What the server last said. Null when we do not both agree. */
    val status: PeerStatus? = null,
    /** They have agreed at least once. */
    val hasAgreed: Boolean = false,
) {
    val id get() = card.contact.id

    /** Null also when it is newer than this app. */
    val figure get() = figureNumber?.let(Figure::of)
}

/**
 * The people this phone shares with, and the last position of each.
 * [AccountStore] opens it: the file is worth nothing without the key it belongs to.
 */
class PeopleStore(folder: File) {
    internal sealed interface Contents {
        data object Missing : Contents
        data object Locked : Contents
        data object Damaged : Contents
        data class Ready(val owner: DeviceId) : Contents
    }

    private data class Book(
        val owner: DeviceId,
        val people: List<Person> = emptyList(),
        /** Removed here, and still to be removed from the server. */
        val revoked: List<DeviceId> = emptyList(),
        /** Those of them who never saw me. */
        val neverSawMe: List<DeviceId> = emptyList(),
    )

    private val file = File(folder, "people.json")
    private var book: Book? = null

    /** Sorted by name. */
    val all: List<Person>
        @Synchronized get() {
            val names = Collator.getInstance()
            return book?.people.orEmpty().sortedWith { a, b -> names.compare(a.card.name, b.card.name) }
        }

    @Synchronized
    operator fun get(id: DeviceId): Person? = book?.people?.firstOrNull { it.id == id }

    /** Adds somebody, or replaces them. */
    fun put(person: Person) = update { it.copy(people = it.people.filter { other -> other.id != person.id } + person) }

    /** Removes somebody at once, and remembers to tell the server. */
    internal fun revoke(id: DeviceId) = update { book ->
        val person = book.people.firstOrNull { it.id == id } ?: return@update book
        book.copy(
            people = book.people - person, revoked = book.revoked + id,
            // Without an agreement of both, the server gave them nothing.
            neverSawMe = if (person.status == null) book.neverSawMe + id else book.neverSawMe,
        )
    }

    /** People removed whom the server does not know about yet. */
    val revoked: List<DeviceId> @Synchronized get() = book?.revoked.orEmpty()

    /** How many of them may still see my last position. */
    val revokedWatchers: Int @Synchronized get() = book?.run { revoked.count { it !in neverSawMe } } ?: 0

    /** The server knows: nothing is left of them. */
    internal fun forget(id: DeviceId) = update { it.copy(revoked = it.revoked - id, neverSawMe = it.neverSawMe - id) }

    /** Does nothing when the person is no longer there. */
    fun change(id: DeviceId, change: (Person) -> Person) =
        update { book -> book.copy(people = book.people.map { if (it.id == id) change(it) else it }) }

    @Synchronized
    internal fun open(): Contents {
        if (!file.exists()) return Contents.Missing
        val text = try {
            file.readText()
        } catch (_: IOException) {
            return Contents.Locked
        }
        val found = try {
            Json.decodeFromString<StoredBook>(text).toBook()
        } catch (_: IllegalArgumentException) {
            return Contents.Damaged
        }
        book = found
        return Contents.Ready(found.owner)
    }

    @Synchronized
    internal fun start(owner: DeviceId) = save(Book(owner))

    @Synchronized
    internal fun erase() {
        book = null
        if (file.exists() && !file.delete()) throw IOException("The people are still there")
    }

    @Synchronized
    private fun update(change: (Book) -> Book) {
        val before = checkNotNull(book) { "The people are not open" }
        val next = change(before)
        if (next != before) save(next)
    }

    private fun save(next: Book) {
        file.replaceWith(Json.encodeToString(StoredBook(next)).toByteArray())
        book = next
    }

    // MARK: How it is written

    @Serializable
    private class StoredBook(
        val owner: String, val people: List<StoredPerson>, val revoked: List<String>,
        /** Missing in the files of earlier versions. */
        val neverSawMe: List<String> = emptyList(),
    ) {
        constructor(book: Book) :
            this(book.owner.hex, book.people.map(::StoredPerson), book.revoked.map { it.hex }, book.neverSawMe.map { it.hex })

        fun toBook() = Book(
            owner.toDeviceId(), people.map { it.toPerson() }, revoked.map { it.toDeviceId() }, neverSawMe.map { it.toDeviceId() },
        )
    }

    @Serializable
    private class StoredPerson(
        val id: String, val key: String, val name: String, val platform: String, val since: Long, val lastCounter: Long,
        val last: StoredPosition?, val figure: Int?, val status: PeerStatus?, val hasAgreed: Boolean,
    ) {
        constructor(person: Person) : this(
            person.id.hex, person.card.contact.publicKey.toHexString(), person.card.name, person.card.platform.code,
            person.since.toEpochMilli(), person.lastCounter, person.last?.let(::StoredPosition), person.figureNumber,
            person.status, person.hasAgreed,
        )

        fun toPerson(): Person {
            val platform = requireNotNull(Platform.entries.firstOrNull { it.code == platform })
            val card = requireNotNull(PersonCard.of(Contact(id.toDeviceId(), key.hexToByteArray()), name, platform))
            return Person(card, Instant.ofEpochMilli(since), lastCounter, last?.toReceived(), figure, status, hasAgreed)
        }
    }

    @Serializable
    private class StoredPosition(
        val isMoving: Boolean, val battery: Int?, val counter: Long, val fixedAt: Long, val sentAt: Long,
        val latE7: Int, val lonE7: Int, val accuracyM: Long, val figure: Int?, val receivedAt: Long,
    ) {
        constructor(received: Received) : this(
            received.position.isMoving, received.position.battery, received.position.counter, received.position.fixedAt,
            received.position.sentAt, received.position.latE7, received.position.lonE7, received.position.accuracyM,
            received.position.figure, received.receivedAt,
        )

        fun toReceived() =
            Received(Position(isMoving, battery, counter, fixedAt, sentAt, latE7, lonE7, accuracyM, figure), receivedAt)
    }
}

internal fun String.toDeviceId(): DeviceId = requireNotNull(DeviceId.fromHex(this)) { "Not a device" }
