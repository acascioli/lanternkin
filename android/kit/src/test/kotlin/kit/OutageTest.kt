package kit

import engine.PauseStore
import kotlinx.coroutines.runBlocking
import message.Identity
import java.time.Instant
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertIs
import kotlin.test.assertNull
import kotlin.test.assertTrue

private const val HOUR = 3_600L

class OutageTest {
    private val phone = Phone()
    private val start: Instant = Instant.ofEpochSecond(50_000)

    @AfterTest
    fun clean() = phone.close()

    private fun watch() = OutageWatch(phone.folder)

    /** One attempt that found no server, by an app that may have been started again. */
    private fun failed(after: Long) = watch().failed(start.plusSeconds(after))

    @Test
    fun sixHoursOfFailuresAreTold() {
        for (time in listOf(0, HOUR, 6 * HOUR - 1)) assertNull(failed(time))
        assertEquals(start, failed(6 * HOUR))
    }

    /** Two attempts far apart may both have met a bad network. */
    @Test
    fun twoFailuresAreNotEnough() {
        for (time in listOf(0, 9 * HOUR)) assertNull(failed(time))
        assertEquals(start, failed(10 * HOUR))
    }

    /** The app is open in the morning and in the evening, each time with a bad network. */
    @Test
    fun aMorningAndAnEveningAreNotEnough() {
        for (second in 0L..<20) failed(second * 15)
        for (second in 0L..<20) assertNull(failed(9 * HOUR + second * 15))
        assertEquals(start, failed(9 * HOUR + HOUR / 2))
    }

    @Test
    fun itIsRepeatedUntilItHasBeenShownAndThenNoMore() {
        for (step in 0L..<3) failed(step * 3 * HOUR)
        assertEquals(start, failed(7 * HOUR))
        watch().told()
        assertNull(failed(20 * HOUR))
    }

    @Test
    fun anAnswerEndsItAndTheNextOneIsNew() {
        for (step in 0L..<3) failed(step * 3 * HOUR)
        watch().told()
        assertTrue(watch().worked())
        assertFalse(watch().worked())
        for (time in listOf(7 * HOUR, 10 * HOUR)) assertNull(failed(time))
        assertEquals(start.plusSeconds(7 * HOUR), failed(13 * HOUR))
    }

    @Test
    fun aClockMovedBackStartsAgain() {
        failed(0)
        for (time in listOf(-24 * HOUR, -21 * HOUR)) assertNull(failed(time))
        assertEquals(start.plusSeconds(-24 * HOUR), failed(-18 * HOUR))
    }

    @Test
    fun onlyAServerThatDoesNotAnswerIsStopped() {
        assertTrue(ServerError.Unreachable.meansStopped && ServerError.Broken.meansStopped)
        assertFalse(ServerError.Unauthorized.meansStopped || ServerError.Refused("bad_request").meansStopped)
    }

    @Test
    fun aMinuteAwayAsksAgain() {
        assertTrue(LockRule.mustAsk(leftAtMs = null, nowMs = 1_000_000))
        assertFalse(LockRule.mustAsk(leftAtMs = 1_000_000, nowMs = 1_059_999))
        assertTrue(LockRule.mustAsk(leftAtMs = 1_000_000, nowMs = 1_060_000))
    }
}

class ErasingTest {
    private val phone = Phone()
    private val server = FakeServer()
    private val store = phone.launch()

    @AfterTest
    fun clean() = phone.close()

    private fun register(): Account {
        store.create(testServer, "Anna")
        store.change { it.copy(isRegistered = true) }
        store.people.put(Person(somebody(), someTime))
        return ready(store)
    }

    /** Erased twice with the first server silent: neither may be forgotten. */
    @Test
    fun everyErasedPhoneIsDeletedFromItsServer() = runBlocking {
        val first = register()
        store.retire()
        assertTrue(store.people.all.isEmpty())
        assertIs<AccountState.New>(store.load())
        val pairing = Pairing(store, server)
        server.isOffline = true
        pairing.deletePrevious()
        assertTrue(pairing.hasPrevious)
        val second = register()
        store.retire()
        server.isOffline = false
        // The process may be another one.
        Pairing(phone.launch(), server).deletePrevious()
        assertEquals(listOf(first, second).map { it.token.hex }, server.requests.map { it.token })
        assertFalse(pairing.hasPrevious)
    }

    @Test
    fun onlyTheDeletedPhoneIsForgotten() {
        val first = register()
        store.retire()
        val second = register()
        store.retire()
        store.forgetPrevious(first.identity.id)
        assertEquals(listOf(second.identity.id), store.previous.map { it.identity.id })
    }

    @Test
    fun aPhoneTheServerNeverKnewLeavesNothing() {
        store.create(testServer, "Anna")
        store.retire()
        assertFalse(Pairing(store, server).hasPrevious)
    }

    /** Otherwise a pause of before would be taken as already told to the server. */
    @Test
    fun whatTheServerWasToldIsForgottenToo() = runBlocking {
        register()
        val sharing = Sharing(store, PauseStore(phone.folder), phone.folder, transport = server, clock = { 0 })
        sharing.startPause(UNTIL_RESUMED)
        store.retire()
        sharing.forget()
        sharing.endPause()
        register()
        server.forget()
        sharing.startPause(UNTIL_RESUMED)
        assertEquals(listOf("PUT /v1/status"), server.calls)
    }

    @Test
    fun theCodeIsTheOneOfTheServer() {
        val id = Identity.create().id
        assertEquals(id.hex.take(8), id.code)
    }
}
