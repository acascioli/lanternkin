package kit

import engine.Fix
import engine.PauseStore
import engine.SendReason
import engine.Source
import kit.FakeServer.Companion.OK
import kit.FakeServer.Companion.problem
import kit.FakeServer.Companion.reply
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import message.Identity
import message.Position
import message.PositionMessage
import java.time.Duration
import java.time.Instant
import java.time.ZoneId
import java.time.ZonedDateTime
import java.util.Base64
import java.util.concurrent.CopyOnWriteArrayList
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

private const val POSITIONS = "PUT /v1/positions"
private const val STATUS = "PUT /v1/status"

/** A registered phone with one person, and clocks moved by hand. */
private class Setup : AutoCloseable {
    val phone = Phone()
    val server = FakeServer()
    val store = phone.launch()
    val marco = Identity.create()
    val reports = CopyOnWriteArrayList<SendReport>()
    @Volatile var date: Instant = Instant.ofEpochSecond(10_000)
    @Volatile private var clock = 0L

    init {
        store.create(testServer, "Anna")
        store.change { it.copy(isRegistered = true) }
        store.people.put(Person(PersonCard.of(marco.contact, "Marco", Platform.IOS)!!, someTime))
    }

    fun advance(seconds: Long) {
        date += Duration.ofSeconds(seconds)
        clock += seconds * 1_000
    }

    /** A new one stands for the app after it was closed and opened again. */
    fun sharing(allowed: Boolean = true) = Sharing(
        store, PauseStore(phone.folder), phone.folder, allowed, server, { date }, { clock }, reports::add,
    )

    fun fix(lat: Double = 45.1234567, accuracy: Float = 12.2f) =
        Fix(lat, -9.7654321, accuracy, Source.GPS, atMs = date.toEpochMilli() - 5_000)

    /** What Marco would read in the positions sent so far. */
    fun read(): List<Position> = server.requests.filter { it.call == POSITIONS }.map { request ->
        val item = request.json["positions"]!!.jsonArray.first().jsonObject
        assertEquals(marco.id.hex, item["to"]!!.jsonPrimitive.content)
        val box = Base64.getDecoder().decode(item["box"]!!.jsonPrimitive.content)
        PositionMessage.open(box, ready(store).identity.contact, marco, lastCounter = -1)
    }

    val orders get() = server.requests.map { it.json["order"]!!.jsonPrimitive.long }
    val states get() = server.requests.mapNotNull { it.json["state"]?.jsonPrimitive?.content }
    val seconds get() = server.requests.map { it.json["seconds"]?.jsonPrimitive?.int }

    override fun close() = phone.close()
}

private suspend fun Sharing.submit(fix: Fix, reason: SendReason = SendReason.MOVING) =
    submit(fix, reason, isMoving = reason == SendReason.MOVING, battery = 50)

class SendingTest {
    private val setup = Setup()
    private val server = setup.server

    @AfterTest
    fun clean() = setup.close()

    @Test
    fun aPositionReachesThePeopleSealed() = runBlocking {
        assertTrue(setup.sharing().submit(setup.fix(), SendReason.DEPARTURE, isMoving = true, battery = 64))
        val expected = Position(
            isMoving = true, battery = 64, counter = setup.orders[0], fixedAt = 9_995, sentAt = 10_000,
            latE7 = 451_234_567, lonE7 = -97_654_321, accuracyM = 13,
        )
        assertEquals(expected, setup.read().single())
        assertFalse("45.1" in server.requests[0].body)
    }

    @Test
    fun myFigureTravelsWithThePosition() = runBlocking {
        val sharing = setup.sharing()
        for (figure in listOf(Figure.DRAGON, null)) {
            setup.store.change { it.copy(figure = figure) }
            sharing.submit(setup.fix())
        }
        assertEquals(listOf(4, null), setup.read().map { it.figure })
    }

    /** At home a new position could take an hour. The old one goes again, with its own age. */
    @Test
    fun newFigureTravelsWithTheLastPosition() = runBlocking {
        val sharing = setup.sharing()
        assertFalse(sharing.sendAgain())
        assertTrue(server.calls.isEmpty())
        sharing.submit(setup.fix(), SendReason.ARRIVAL)
        setup.advance(3_600)
        setup.store.change { it.copy(figure = Figure.MECH) }
        assertTrue(sharing.sendAgain())
        val sent = setup.read()
        assertEquals(listOf(null, 6), sent.map { it.figure })
        assertEquals(listOf(9_995L, 9_995L), sent.map { it.fixedAt })
        assertEquals(listOf(10_000L, 13_600L), sent.map { it.sentAt })
        assertTrue(sent[1].counter > sent[0].counter)
    }

    /** The message on its way was sealed before the last choice. */
    @Test
    fun figureChosenWhileAMessageTravelsIsSentToo() = runBlocking {
        val sharing = setup.sharing()
        sharing.submit(setup.fix(), SendReason.ARRIVAL)
        setup.store.change { it.copy(figure = Figure.MECH) }
        val started = CompletableDeferred<Unit>()
        val arrives = CompletableDeferred<Unit>()
        server.whileTravelling = {
            started.complete(Unit)
            arrives.await()
        }
        val first = async { sharing.sendAgain() }
        started.await()
        server.whileTravelling = null
        setup.store.change { it.copy(figure = Figure.DRAGON) }
        val second = async { sharing.sendAgain() }
        delay(100)
        arrives.complete(Unit)
        first.await()
        second.await()
        assertEquals(listOf(null, 6, 4), setup.read().map { it.figure })
    }

    @Test
    fun whatGoesAgainWaitsForTheNetwork() = runBlocking {
        val sharing = setup.sharing()
        sharing.submit(setup.fix(), SendReason.ARRIVAL)
        setup.store.change { it.copy(figure = Figure.MECH) }
        server.isOffline = true
        // There is something to send, so nobody has to look for a new position.
        assertTrue(sharing.sendAgain())
        server.isOffline = false
        assertTrue(sharing.retry(now = true))
        assertEquals(6, setup.read().last().figure)
    }

    @Test
    fun aPauseLeavesNothingToSendAgain() = runBlocking {
        val sharing = setup.sharing()
        sharing.submit(setup.fix(), SendReason.ARRIVAL)
        sharing.startPause(UNTIL_RESUMED)
        assertFalse(sharing.sendAgain())
        assertEquals(1, setup.read().size)
    }

    @Test
    fun nobodyToTellMeansNoRequest() = runBlocking {
        setup.store.people.revoke(setup.marco.id)
        assertTrue(setup.sharing().submit(setup.fix()))
        assertTrue(server.calls.isEmpty())
    }

    @Test
    fun unregisteredPhoneSendsNothing() = runBlocking {
        setup.store.change { it.copy(isRegistered = false) }
        val sharing = setup.sharing()
        assertFalse(sharing.submit(setup.fix()))
        assertEquals(Sharing.Problem.NotRegistered, sharing.status().problem)
        assertTrue(server.calls.isEmpty())
    }

    @Test
    fun lockedPhoneSendsNothing() = runBlocking {
        setup.phone.vault.isLocked = true
        val sharing = setup.sharing()
        assertFalse(sharing.submit(setup.fix()))
        assertEquals(Sharing.Problem.Storage, sharing.status().problem)
        setup.phone.vault.isLocked = false
        assertTrue(sharing.retry())
        assertEquals(1, setup.read().size)
    }

    @Test
    fun onlyTheLatestPositionWaits() = runBlocking {
        val sharing = setup.sharing()
        server.isOffline = true
        for (lat in listOf(1.0, 2.0, 3.0)) assertFalse(sharing.submit(setup.fix(lat)))
        assertEquals(Sharing.Problem.Server(ServerError.Unreachable), sharing.status().problem)
        server.isOffline = false
        assertTrue(sharing.retry(now = true))
        assertTrue(sharing.retry(now = true))
        assertEquals(listOf(30_000_000), setup.read().map { it.latE7 })
        assertNull(sharing.status().problem)
    }

    @Test
    fun waitsGrowAfterEachFailure() = runBlocking {
        val sharing = setup.sharing()
        server.answer(POSITIONS, reply(502, ""))
        sharing.submit(setup.fix())
        val steps = listOf(29 to 1, 1 to 2, 59 to 2, 1 to 3, 119 to 3, 1 to 4, 240 to 5, 480 to 6, 899 to 6, 1 to 7, 900 to 8)
        for ((wait, tries) in steps) {
            setup.advance(wait.toLong())
            sharing.retry()
            assertEquals(tries, server.calls.size, "after $wait")
        }
    }

    @Test
    fun waitsStartAgainAfterASuccess() = runBlocking {
        val sharing = setup.sharing()
        repeat(2) {
            server.isOffline = true
            sharing.submit(setup.fix())
            server.isOffline = false
            setup.advance(29)
            assertFalse(sharing.retry())
            setup.advance(1)
            assertTrue(sharing.retry())
        }
    }

    /** With the app closed nobody else would try again: an alarm needs to know when. */
    @Test
    fun saysWhenToTryAgain() = runBlocking {
        val sharing = setup.sharing()
        assertNull(sharing.status().retryAtMs)
        server.isOffline = true
        sharing.submit(setup.fix(), SendReason.ARRIVAL)
        assertEquals(30_000L, sharing.status().retryAtMs)
        setup.advance(30)
        sharing.retry()
        assertEquals(90_000L, sharing.status().retryAtMs)
        // A new position does not bring the attempt forward, and does not lose it.
        sharing.submit(setup.fix())
        assertEquals(90_000L, sharing.status().retryAtMs)
        server.isOffline = false
        setup.advance(60)
        assertTrue(sharing.retry())
        assertNull(sharing.status().retryAtMs)
    }

    @Test
    fun saysWhenToTellThePauseAgain() = runBlocking {
        val sharing = setup.sharing()
        server.isOffline = true
        sharing.startPause(setup.date.plusSeconds(600))
        assertEquals(30_000L, sharing.status().retryAtMs)
    }

    /** Only a new invite helps. */
    @Test
    fun doesNotInsistWhenTheServerDoesNotKnowThePhone() = runBlocking {
        val sharing = setup.sharing()
        server.answer(POSITIONS, problem(401, "unauthorized"))
        sharing.submit(setup.fix())
        assertEquals(Sharing.Problem.NotRegistered, sharing.status().problem)
        assertNull(sharing.status().retryAtMs)
    }

    /** The clock was moved back after the position was taken. */
    @Test
    fun positionIsNeverTakenAfterItIsSent() = runBlocking {
        setup.sharing().submit(setup.fix().copy(atMs = setup.date.toEpochMilli() + 3_600_000))
        assertEquals(10_000, setup.read().single().fixedAt)
    }

    @Test
    fun refusedPositionIsNotRepeated() = runBlocking {
        val sharing = setup.sharing()
        server.answer(POSITIONS, problem(400, "bad_request"))
        sharing.submit(setup.fix())
        sharing.retry(now = true)
        assertEquals(1, server.calls.size)
    }

    @Test
    fun outOfOrderJumpsAheadAndTriesAgain() = runBlocking {
        server.answer(POSITIONS, reply(409, """{"error":"out_of_order","last":5000000}"""), reply(200, """{"notShared":[]}"""))
        assertTrue(setup.sharing().submit(setup.fix()))
        assertEquals(2, setup.orders.size)
        assertTrue(setup.orders[1] > 5_000_000)
        assertEquals(setup.orders[1], setup.read()[1].counter)
    }

    /** A server that always says no must not be asked for ever. */
    @Test
    fun correctionsComeToAnEnd() = runBlocking {
        for (body in listOf("""{"error":"out_of_order","last":5}""", """{"error":"not_active"}""")) {
            server.forget()
            server.answer(POSITIONS, reply(409, body))
            server.answer(STATUS, OK)
            assertFalse(setup.sharing().submit(setup.fix()))
            assertTrue(server.calls.size < 10)
        }
    }

    @Test
    fun notActiveDeclaresAndThenSends() = runBlocking {
        server.answer(POSITIONS, problem(409, "not_active"), reply(200, """{"notShared":[]}"""))
        assertTrue(setup.sharing().submit(setup.fix()))
        assertEquals(listOf(POSITIONS, STATUS, POSITIONS), server.calls)
        assertEquals(listOf("active"), setup.states)
    }

    /** They read my code after I read theirs: at home, nothing else would send for a long time. */
    @Test
    fun whoAgreesLaterReceivesTheLastPosition() = runBlocking {
        server.answer(POSITIONS, reply(200, """{"notShared":["${setup.marco.id.hex}"]}"""), reply(200, """{"notShared":[]}"""))
        val sharing = setup.sharing()
        sharing.submit(setup.fix(), SendReason.START)
        assertEquals(setOf(setup.marco.id), sharing.status().notShared)
        sharing.agreed(emptySet())
        assertEquals(listOf(POSITIONS), server.calls)
        setup.advance(600)
        sharing.agreed(setOf(setup.marco.id))
        assertEquals(listOf(9_995L, 9_995L), setup.read().map { it.fixedAt })
        assertTrue(sharing.status().notShared.isEmpty())
        sharing.agreed(setOf(setup.marco.id))
        assertEquals(listOf(POSITIONS, POSITIONS), server.calls)
    }

    @Test
    fun positionsFromBeforeAPauseAreNeverSentAgain() = runBlocking {
        server.answer(POSITIONS, reply(200, """{"notShared":["${setup.marco.id.hex}"]}"""))
        for (agreesDuringIt in listOf(true, false)) {
            server.forget()
            val sharing = setup.sharing()
            sharing.submit(setup.fix(), SendReason.START)
            sharing.startPause(setup.date.plusSeconds(60))
            if (agreesDuringIt) sharing.agreed(setOf(setup.marco.id))
            sharing.endPause()
            sharing.agreed(setOf(setup.marco.id))
            assertEquals(listOf(POSITIONS, STATUS, STATUS), server.calls)
        }
    }

    @Test
    fun unknownTokenAsksForANewInvite() = runBlocking {
        server.answer(POSITIONS, problem(401, "unauthorized"))
        val sharing = setup.sharing()
        sharing.submit(setup.fix())
        assertEquals(Sharing.Problem.NotRegistered, sharing.status().problem)
        assertFalse(ready(setup.store).isRegistered)
    }

    @Test
    fun lastSendIsRememberedAcrossLaunches() = runBlocking {
        setup.sharing().submit(setup.fix(), SendReason.ARRIVAL)
        val status = setup.sharing().status()
        assertEquals(setup.date, status.lastSentAt)
        assertEquals(SendReason.ARRIVAL, status.lastReason)
    }

    @Test
    fun everyRequestIsReported() = runBlocking {
        server.isOffline = true
        setup.sharing().submit(setup.fix(), SendReason.ARRIVAL)
        assertEquals(SendReport.Kind.Position(SendReason.ARRIVAL), setup.reports.single().kind)
        assertEquals(ServerError.Unreachable, setup.reports.single().error)
    }

    @Test
    fun anErasedAccountLeavesNothingBehind() = runBlocking {
        val sharing = setup.sharing()
        sharing.submit(setup.fix())
        sharing.forget()
        setup.store.erase()
        assertNull(sharing.status().lastSentAt)
        assertNull(setup.sharing().status().lastSentAt)
        assertFalse(sharing.sendAgain())
    }
}

class PauseTest {
    private val setup = Setup()
    private val server = setup.server

    @AfterTest
    fun clean() = setup.close()

    @Test
    fun pausedPhoneSendsNothing() = runBlocking {
        val sharing = setup.sharing()
        val end = setup.date.plusSeconds(600)
        assertTrue(sharing.startPause(end))
        assertTrue(sharing.submit(setup.fix()))
        assertEquals(listOf(STATUS), server.calls)
        assertEquals(listOf<Int?>(600), setup.seconds)
        assertEquals(SharingState.PAUSED, sharing.status().state)
        assertEquals(end, sharing.status().pausedUntil)
    }

    @Test
    fun pauseWithoutEndHasNoSeconds() = runBlocking {
        setup.sharing().startPause(UNTIL_RESUMED)
        assertEquals(listOf("paused"), setup.states)
        assertEquals(listOf(null), setup.seconds)
        assertEquals(UNTIL_RESUMED, setup.sharing().status().pausedUntil)
    }

    @Test
    fun pauseDropsWhatWasWaiting() = runBlocking {
        val sharing = setup.sharing()
        server.isOffline = true
        sharing.submit(setup.fix())
        server.isOffline = false
        sharing.startPause(setup.date.plusSeconds(600))
        sharing.endPause()
        assertEquals(listOf(STATUS, STATUS), server.calls)
        assertEquals(listOf("paused", "active"), setup.states)
    }

    @Test
    fun pauseWithoutNetworkStopsSendingAndWarns() = runBlocking {
        val sharing = setup.sharing()
        sharing.submit(setup.fix())
        server.forget()
        server.isOffline = true
        assertFalse(sharing.startPause(setup.date.plusSeconds(600)))
        assertTrue(sharing.status().mayStillBeVisible)

        // The app is closed, and starts again a minute later with the network back.
        setup.advance(60)
        server.isOffline = false
        val again = setup.sharing()
        assertTrue(again.status().mayStillBeVisible)
        again.submit(setup.fix())
        assertEquals(listOf(STATUS), server.calls)
        assertEquals(listOf<Int?>(540), setup.seconds)
        assertFalse(again.status().mayStillBeVisible)
    }

    /** The server has it, even if its answer never came back. */
    @Test
    fun firstPositionWithoutAnswerMayBeVisible() = runBlocking {
        val sharing = setup.sharing()
        server.answer(POSITIONS, FakeServer.Reply.Lost)
        sharing.submit(setup.fix(), SendReason.START)
        assertNull(sharing.status().lastSentAt)
        server.isOffline = true
        sharing.startPause(setup.date.plusSeconds(600))
        assertTrue(sharing.status().mayStillBeVisible)
        assertTrue(setup.sharing().status().mayStillBeVisible)
    }

    @Test
    fun nothingIsVisibleBeforeTheFirstPosition() = runBlocking {
        val sharing = setup.sharing()
        server.isOffline = true
        sharing.startPause(setup.date.plusSeconds(600))
        assertFalse(sharing.status().mayStillBeVisible)
    }

    @Test
    fun pauseInterruptsTheSendInProgress() = runBlocking {
        val sharing = setup.sharing()
        val travelling = CompletableDeferred<Unit>()
        server.whileTravelling = { request ->
            if (request.call == POSITIONS) {
                travelling.complete(Unit)
                delay(30_000)
            }
        }
        val send = async { sharing.submit(setup.fix()) }
        travelling.await()
        val before = System.nanoTime()
        assertTrue(sharing.startPause(setup.date.plusSeconds(600)))
        assertTrue(System.nanoTime() - before < 5_000_000_000)
        send.await()
        // The old one may still arrive, but with a lower number.
        assertEquals(listOf("paused"), setup.states)
        assertEquals(setup.orders.max(), setup.orders.last())
        assertEquals(STATUS, server.calls.last())
    }

    @Test
    fun expiredPauseDeclaresAndSends() = runBlocking {
        val sharing = setup.sharing()
        sharing.startPause(setup.date.plusSeconds(600))
        setup.advance(601)
        assertEquals(SharingState.ACTIVE, sharing.status().state)
        setup.sharing().submit(setup.fix(), SendReason.START)
        assertEquals(listOf(STATUS, STATUS, POSITIONS), server.calls)
        assertEquals(listOf("paused", "active"), setup.states)
    }

    @Test
    fun changingTheLengthDeclaresAgain() = runBlocking {
        val sharing = setup.sharing()
        sharing.startPause(setup.date.plusSeconds(600))
        sharing.startPause(setup.date.plusSeconds(60))
        assertEquals(listOf<Int?>(600, 60), setup.seconds)
    }

    @Test
    fun pauseAlreadyDeclaredIsNotRepeatedAtEveryLaunch() = runBlocking {
        setup.sharing().startPause(setup.date.plusSeconds(600))
        assertTrue(setup.sharing().retry())
        assertEquals(1, server.calls.size)
    }

    @Test
    fun missingPermissionIsDeclared() = runBlocking {
        val sharing = setup.sharing()
        sharing.setAllowed(false)
        sharing.submit(setup.fix())
        sharing.setAllowed(true)
        assertEquals(listOf("blocked", "active"), setup.states)
        assertEquals(listOf(STATUS, STATUS), server.calls)
    }

    @Test
    fun pauseCountsMoreThanTheMissingPermission() = runBlocking {
        val sharing = setup.sharing(allowed = false)
        sharing.startPause(setup.date.plusSeconds(600))
        assertEquals(SharingState.PAUSED, sharing.status().state)
        sharing.endPause()
        assertEquals(listOf("paused", "blocked"), setup.states)
    }

    @Test
    fun pauseThatCannotBeStoredIsAnError() = runBlocking {
        val sharing = setup.sharing()
        setup.phone.folder.setWritable(false)
        assertFailsWith<java.io.IOException> { sharing.startPause(setup.date.plusSeconds(600)) }
        assertTrue(server.calls.isEmpty())
    }

    @Test
    fun thePhoneIsRightAboutItself() = runBlocking {
        val sharing = setup.sharing()
        sharing.serverBelieves(SharingState.ACTIVE)
        assertTrue(server.calls.isEmpty())
        sharing.serverBelieves(SharingState.PAUSED)
        assertEquals(listOf("active"), setup.states)
        sharing.startPause(setup.date.plusSeconds(600))
        sharing.serverBelieves(SharingState.PAUSED)
        assertEquals(listOf("active", "paused"), setup.states)
        sharing.serverBelieves(SharingState.ACTIVE)
        assertEquals(listOf("active", "paused", "paused"), setup.states)
    }
}

class PauseLengthTest {
    private val rome = ZoneId.of("Europe/Rome")
    private fun at(day: Int, hour: Int, minute: Int = 0, month: Int = 6): Instant =
        ZonedDateTime.of(2026, month, day, hour, minute, 0, 0, rome).toInstant()

    private fun tomorrow(from: Instant) = PauseLength.UNTIL_TOMORROW.end(from, rome)

    @Test
    fun tomorrowBeginsAtEight() {
        assertEquals(at(11, 8), tomorrow(at(10, 14, 30)))
        assertEquals(at(11, 8), tomorrow(at(10, 23, 59)))
    }

    @Test
    fun afterMidnightItIsStillTheSameNight() {
        assertEquals(at(11, 8), tomorrow(at(11, 1)))
        assertEquals(at(12, 8), tomorrow(at(11, 7)))
    }

    /** The clocks change in the night of 25 October 2026. */
    @Test
    fun tomorrowFollowsTheClocks() {
        val evening = at(24, 20, month = 10)
        assertEquals(at(25, 8, month = 10), tomorrow(evening))
        assertEquals(13, Duration.between(evening, tomorrow(evening)).toHours())
    }

    @Test
    fun otherLengths() {
        assertEquals(at(10, 15), PauseLength.HOUR.end(at(10, 14), rome))
        assertEquals(UNTIL_RESUMED, PauseLength.UNTIL_RESUMED.end(at(10, 14), rome))
    }
}
