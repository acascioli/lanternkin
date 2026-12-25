package kit

import kit.FakeServer.Companion.problem
import kit.FakeServer.Companion.reply
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import message.Identity
import message.MessageError
import message.Position
import message.PositionMessage
import java.io.File
import java.time.Duration
import java.time.Instant
import java.util.Base64
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

private const val HOUR = 3_600L
private const val POSITIONS = "GET /v1/positions"
private const val SERVER_START = 1_000_000L

/** Anna's phone, who reads Marco. The clock of the server is hours away from hers. */
private class Reader(platform: Platform = Platform.IOS) : AutoCloseable {
    val phone = Phone()
    val server = FakeServer()
    val store = phone.launch()
    val marco = Identity.create()
    @Volatile var date: Instant = Instant.ofEpochSecond(1_018_000)
        private set
    @Volatile private var clock = 500_000L

    init {
        store.create(testServer, "Anna")
        store.change { it.copy(isRegistered = true) }
        store.people.put(Person(PersonCard.of(marco.contact, "Marco", platform)!!, someTime))
    }

    fun pass(seconds: Long) {
        moveClock(seconds)
        clock += seconds * 1_000
    }

    /** Somebody changes the clock of the phone. */
    fun moveClock(seconds: Long) {
        date += Duration.ofSeconds(seconds)
    }

    /** The phone is switched off: its monotonic clock starts again. */
    fun restart() {
        clock = 3_000
    }

    fun ago(seconds: Long): Instant = date.minusSeconds(seconds)
    fun inbox() = Inbox(store, phone.folder, server, { date }, { clock })
    val person get() = store.people[marco.id]!!
    fun box(position: Position) = PositionMessage.seal(position, marco, ready(store).identity.contact)

    /** Prepares the next answers. [peer] null: Marco is not in the list. */
    fun answer(now: Long = SERVER_START, me: String = "active", peer: String?) {
        val peers = peer?.let { """[{"id":"${marco.id.hex}",$it}]""" } ?: "[]"
        server.answer(POSITIONS, reply(200, """{"now":$now,"self":{"state":"$me","since":1},"peers":$peers}"""))
    }

    fun active(box: ByteArray?, receivedAt: Long = SERVER_START, since: Long = 1): String {
        val content = box?.let { ""","box":"${Base64.getEncoder().encodeToString(it)}","receivedAt":$receivedAt""" }.orEmpty()
        return """"state":"active","since":$since$content"""
    }

    /** Reads one position of Marco, received by the server [ago] seconds before. */
    suspend fun read(inbox: Inbox, position: Position, ago: Long = 0) {
        answer(peer = active(box(position), receivedAt = SERVER_START - ago))
        inbox.refresh()
    }

    override fun close() = phone.close()
}

class InboxTest {
    private val reader = Reader()
    private val inbox = reader.inbox()

    @AfterTest
    fun clean() = reader.close()

    private fun presence(inbox: Inbox = this.inbox) = inbox.presence(reader.person)

    /** Also when the answer to the new pairing was lost, and only the positions say that they agree again. */
    @Test
    fun agreeingAgainStartsANewTime() = runBlocking {
        val first = Instant.ofEpochSecond(1_000)
        reader.store.people.change(reader.marco.id) { it.copy(since = first) }
        repeat(2) {
            reader.answer(peer = reader.active(null))
            inbox.refresh()
            assertEquals(first, reader.person.since)
        }
        reader.answer(peer = null)
        inbox.refresh()
        assertEquals(first, reader.person.since)
        reader.answer(peer = reader.active(null))
        inbox.refresh()
        assertEquals(reader.date, reader.person.since)
    }

    @Test
    fun positionIsReadAndKept() = runBlocking {
        val sent = position(counter = 5)
        reader.read(inbox, sent)
        assertEquals(Received(sent, SERVER_START), reader.person.last)
        assertEquals(5, reader.person.lastCounter)
        assertEquals(Presence.Live(reader.date), presence(reader.inbox()))
    }

    /** The clocks of the two phones are never compared. */
    @Test
    fun ageDoesNotDependOnTheSendersClock() = runBlocking {
        for ((counter, error) in listOf(-5 * HOUR, 0, 5 * HOUR).withIndex()) {
            reader.read(inbox, position(counter + 5L, fixedAt = 2_000_000 + error, sentAt = 2_000_060 + error), ago = 240)
            assertEquals(Presence.Live(reader.ago(300)), presence())
        }
    }

    @Test
    fun timePassesBetweenTwoReadingsAlsoWhenTheClockIsMoved() = runBlocking {
        reader.read(inbox, position(counter = 5), ago = 60)
        reader.pass(120)
        reader.moveClock(-5 * HOUR)
        assertEquals(Presence.Live(reader.ago(180)), presence())
    }

    @Test
    fun ageSurvivesARestartOfThePhone() = runBlocking {
        reader.read(inbox, position(counter = 5), ago = 60)
        reader.pass(2 * HOUR)
        reader.restart()
        reader.server.isOffline = true
        val again = reader.inbox()
        assertEquals(PairingProblem.Server(ServerError.Unreachable), assertFailsWith<PairingProblem> { again.refresh() })
        assertEquals(Presence.Live(reader.ago(60 + 2 * HOUR)), presence(again))
    }

    /** The same box again, even if the server says it has just arrived, is not a new signal. */
    @Test
    fun sameBoxDoesNotBecomeYounger() = runBlocking {
        val sent = position(counter = 5)
        reader.read(inbox, sent, ago = 600)
        reader.pass(300)
        reader.answer(now = SERVER_START + 300, peer = reader.active(reader.box(sent), receivedAt = SERVER_START + 300))
        inbox.refresh()
        assertEquals(Presence.Live(reader.ago(900)), presence())
        assertNull(inbox.problemWith(reader.marco.id))
    }

    /** Whoever pauses withdraws the place, not the figure. */
    @Test
    fun figureOutlivesThePositionAndFollowsTheNextOne() = runBlocking {
        reader.read(inbox, position(counter = 5).copy(figure = 9))
        assertEquals(Figure.HORROR, reader.person.figure)
        reader.answer(peer = """"state":"paused","since":2""")
        inbox.refresh()
        assertNull(reader.person.last)
        assertEquals(Figure.HORROR, reader.person.figure)
        reader.read(inbox, position(counter = 6))
        assertNull(reader.person.figure)
    }

    @Test
    fun olderOrBrokenBoxesLeaveTheLastPosition() = runBlocking {
        reader.read(inbox, position(counter = 5))
        val before = reader.person
        reader.read(inbox, position(counter = 4))
        assertEquals(before, reader.person)
        assertNull(inbox.problemWith(reader.marco.id))
        val damaged = reader.box(position(counter = 6))
        damaged[40] = (damaged[40].toInt() xor 1).toByte()
        reader.answer(peer = reader.active(damaged))
        inbox.refresh()
        assertEquals(before, reader.person)
        assertEquals(MessageError.DAMAGED, inbox.problemWith(reader.marco.id))
        reader.read(inbox, position(counter = 7))
        assertNull(inbox.problemWith(reader.marco.id))
        assertEquals(7, reader.person.lastCounter)
    }

    @Test
    fun pauseWithdrawsThePosition() = runBlocking {
        reader.read(inbox, position(counter = 5))
        reader.answer(peer = """"state":"paused","since":${SERVER_START - 60},"until":${SERVER_START + 600}""")
        inbox.refresh()
        assertNull(reader.person.last)
        assertEquals(5, reader.person.lastCounter)
        assertEquals(Presence.Paused(reader.ago(60), until = reader.ago(-600)), presence())
        reader.pass(601)
        assertEquals(Presence.PauseEnded(reader.ago(1)), presence())
        // An old box that comes back is not believed.
        reader.read(inbox, position(counter = 5))
        assertEquals(Presence.Waiting, presence())
    }

    /** The pause began and ended between two readings. */
    @Test
    fun pauseThatWasNeverSeenAlsoWithdrawsThePosition() = runBlocking {
        reader.read(inbox, position(counter = 5), ago = 600)
        reader.answer(peer = reader.active(null, since = SERVER_START - 10))
        inbox.refresh()
        assertNull(reader.person.last)
    }

    /** For example after the server was restored from a copy. */
    @Test
    fun positionLostByTheServerStaysHere() = runBlocking {
        reader.read(inbox, position(counter = 5), ago = 600)
        reader.answer(peer = reader.active(null, since = 1))
        inbox.refresh()
        assertEquals(Presence.Live(reader.ago(600)), presence())
    }

    @Test
    fun agreementsBeginAndEnd() = runBlocking {
        reader.answer(peer = null)
        inbox.refresh()
        assertEquals(Presence.NotAgreed, presence())
        reader.answer(peer = reader.active(null))
        inbox.refresh()
        assertEquals(Presence.Waiting, presence())
        reader.read(inbox, position(counter = 5))
        reader.answer(peer = null)
        inbox.refresh()
        assertEquals(Presence.Stopped, presence())
        assertNull(reader.person.last)
    }

    /** While I am paused the server hides the others: it does not mean that they stopped. */
    @Test
    fun myPauseSaysNothingAboutTheOthers() = runBlocking {
        reader.read(inbox, position(counter = 5))
        val before = reader.person
        reader.answer(me = "paused", peer = null)
        assertEquals(SharingState.PAUSED, inbox.refresh().state)
        assertEquals(before, reader.person)
    }

    @Test
    fun missingPermissionIsNotSilence() = runBlocking {
        reader.answer(peer = """"state":"blocked","since":${SERVER_START - 60}""")
        inbox.refresh()
        assertEquals(Presence.Blocked(reader.ago(60)), presence())
    }

    @Test
    fun theReadingAskedLastWins() = runBlocking {
        val slow = reader.box(position(counter = 5))
        val started = CompletableDeferred<Unit>()
        val finish = CompletableDeferred<Unit>()
        reader.answer(peer = reader.active(slow))
        reader.server.whileTravelling = {
            started.complete(Unit)
            finish.await()
        }
        val first = async { inbox.refresh() }
        started.await()
        reader.server.whileTravelling = null
        reader.pass(10)
        reader.answer(now = SERVER_START + 10, peer = """"state":"paused","since":${SERVER_START + 5}""")
        inbox.refresh()
        reader.answer(peer = reader.active(slow))
        finish.complete(Unit)
        first.await()
        assertEquals(Presence.Paused(reader.ago(5), until = null), presence())
    }

    /** Never "now": without the time of the server nobody knows how old it is. */
    @Test
    fun withoutTheTimeOfTheServerTheAgeIsUnknown() = runBlocking {
        reader.read(inbox, position(counter = 5))
        File(reader.phone.folder, "server-time.json").delete()
        assertEquals(Presence.Undated, presence(reader.inbox()))
    }

    @Test
    fun clockMovedBackBetweenLaunchesMakesTheAgeUnknown() = runBlocking {
        reader.read(inbox, position(counter = 5))
        reader.restart()
        // Phones correct their clock by a few seconds now and then.
        reader.moveClock(-20)
        assertTrue(presence(reader.inbox()) is Presence.Live)
        reader.moveClock(-HOUR)
        assertEquals(Presence.Undated, presence(reader.inbox()))
    }

    /** Sealed by somebody we know does not mean sensible. */
    @Test
    fun impossibleTimesDoNotStopTheApp() = runBlocking {
        val (first, last) = Long.MIN_VALUE to Long.MAX_VALUE
        val times = listOf(first to last, last to first, first to first, last to last, 0L to last)
        for ((counter, time) in times.withIndex()) {
            reader.read(inbox, position(counter + 5L, fixedAt = time.first, sentAt = time.second), ago = 10)
            assertFalse(PersonStatus.of(presence(), reader.person.last, Wording(Language.ITALIAN, reader.date)).sentence.isEmpty())
        }
    }

    @Test
    fun impossibleTimesOfTheServerDoNotStopTheApp() = runBlocking {
        val (first, last) = Long.MIN_VALUE to Long.MAX_VALUE
        val answers = listOf(
            last to """"state":"paused","since":$first,"until":$last""",
            first to """"state":"paused","since":$last,"until":$last""",
            first to """"state":"blocked","since":$last""",
        )
        for ((now, peer) in answers) {
            reader.answer(now = now, peer = peer)
            inbox.refresh()
            assertFalse(PersonStatus.of(presence(), null, Wording(Language.ITALIAN, reader.date)).sentence.isEmpty())
        }
    }

    /** Measured after it was sent: a wrong clock must not make it look newer. */
    @Test
    fun aPositionFromTheFutureIsNotNewer() = runBlocking {
        reader.read(inbox, position(counter = 5, fixedAt = 90_000, sentAt = 100, isMoving = true), ago = 1_800)
        assertEquals(Presence.Silent(reader.ago(1_800)), presence())
    }

    @Test
    fun unknownTokenAsksForANewInvite() = runBlocking {
        reader.server.answer(POSITIONS, problem(401, "unauthorized"))
        assertEquals(PairingProblem.NotRegistered, assertFailsWith<PairingProblem> { inbox.refresh() })
        assertFalse(ready(reader.store).isRegistered)
    }

    @Test
    fun silenceBeginsAtItsLimit() = runBlocking {
        val limits = listOf(
            Triple(Platform.IOS, true, 1_800L), Triple(Platform.ANDROID, true, 1_800L),
            Triple(Platform.IOS, false, 43_200L), Triple(Platform.ANDROID, false, 7_200L),
        )
        for ((platform, isMoving, limit) in limits) Reader(platform).use { reader ->
            val inbox = reader.inbox()
            reader.read(inbox, position(counter = 5, isMoving = isMoving), ago = limit - 1)
            assertEquals(Presence.Live(reader.ago(limit - 1)), inbox.presence(reader.person))
            reader.pass(1)
            assertEquals(Presence.Silent(reader.ago(limit)), inbox.presence(reader.person))
        }
    }
}
