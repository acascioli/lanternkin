package kit

import kit.FakeServer.Companion.problem
import kit.FakeServer.Companion.reply
import kotlinx.coroutines.runBlocking
import message.Contact
import message.DeviceId
import message.Identity
import java.time.Instant
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertIs
import kotlin.test.assertNull
import kotlin.test.assertTrue

private val invite = Secret.random()
private val otherServer = ServerAddress.parse("https://example.net")!!
private val firstCode = PairingCode.First(testServer, invite).text

private fun personCode(card: PersonCard, invite: Secret? = kit.invite, server: ServerAddress = testServer) =
    PairingCode.Someone(server, invite, card).text

private fun confirming(id: DeviceId) = "POST /v1/shares/${id.hex}/confirm"
private fun removing(id: DeviceId) = "DELETE /v1/shares/${id.hex}"

class PairingTest {
    private val phone = Phone()
    private val server = FakeServer()
    private val marco = somebody("Marco")
    private val hisId = marco.contact.id

    @AfterTest
    fun clean() = phone.close()

    /** The app after it was closed and opened again. */
    private fun launch(): Pair<Pairing, AccountStore> {
        val store = phone.launch()
        return Pairing(store, server) to store
    }

    private suspend fun registered(): Pair<Pairing, AccountStore> {
        val (pairing, store) = launch()
        assertEquals(Scanned.Registered, pairing.scan(firstCode, "Anna"))
        server.forget()
        return pairing to store
    }

    private suspend fun assertProblem(expected: PairingProblem, work: suspend () -> Unit) =
        assertEquals(expected, assertFailsWith<PairingProblem> { work() })

    @Test
    fun firstCodeRegistersThisPhone() = runBlocking {
        val (pairing, store) = launch()
        assertEquals(Scanned.Registered, pairing.scan(firstCode, "Anna"))
        val account = ready(store)
        assertTrue(account.isRegistered)
        assertEquals(
            json("""{"id":"${account.identity.id.hex}","invite":"${invite.hex}","token":"${account.token.hex}"}"""),
            server.requests.single().json,
        )
        assertProblem(PairingProblem.AlreadyRegistered) { pairing.scan(firstCode, "Anna") }
    }

    @Test
    fun readingACodeSharesNothing() = runBlocking {
        val (pairing, store) = launch()
        assertEquals(Scanned.Someone(marco, isKnown = false, sameName = null), pairing.scan(personCode(marco), "Anna"))
        assertEquals(listOf("POST /v1/devices"), server.calls)
        assertTrue(store.people.all.isEmpty())
    }

    @Test
    fun confirmingSharesWithThem() = runBlocking {
        val (pairing, store) = registered()
        server.answer(confirming(hisId), reply(200, """{"active":false}"""), reply(200, """{"active":true}"""))
        assertFalse(pairing.confirm(marco))
        assertEquals(listOf(marco), store.people.all.map { it.card })
        // While this phone is paused the server says nothing about the others: only this answer tells.
        assertNull(store.people[hisId]?.status)
        assertTrue(pairing.confirm(marco))
        assertEquals(SharingState.ACTIVE, store.people.all.single().status?.state)
        assertTrue(store.people.all.single().hasAgreed)
    }

    /** They stopped, and now start again: they have to read my code once more. */
    @Test
    fun pairingAgainWaitsForThemAgain() = runBlocking {
        val (pairing, store) = registered()
        pairing.confirm(marco)
        store.people.change(hisId) { it.copy(hasAgreed = true, status = null) }
        server.answer(confirming(hisId), reply(200, """{"active":false}"""))
        pairing.confirm(marco)
        assertEquals(false, store.people[hisId]?.hasAgreed)
    }

    /** "Who sees me" says since when: not since before they had stopped. */
    @Test
    fun pairingAgainAfterAnInterruptionStartsANewTime() = runBlocking {
        val (pairing, store) = registered()
        for (agreesAtOnce in listOf(true, false)) {
            store.people.put(Person(marco, Instant.ofEpochSecond(1_000), lastCounter = 9, hasAgreed = true))
            server.answer(confirming(hisId), reply(200, "{\"active\":$agreesAtOnce}"))
            pairing.confirm(marco)
            assertTrue(store.people[hisId]!!.since > Instant.now().minusSeconds(60))
            assertEquals(9, store.people[hisId]!!.lastCounter)
        }
    }

    /** Who never agreed has never seen me: removing them must not add somebody to "Who sees me". */
    @Test
    fun onlyWhoSawMeIsStillCounted() = runBlocking {
        val (_, store) = registered()
        val luca = somebody()
        store.people.put(Person(marco, Instant.now(), status = PeerStatus(SharingState.ACTIVE, since = 5), hasAgreed = true))
        store.people.put(Person(luca, Instant.now()))
        store.people.revoke(luca.contact.id)
        assertEquals(0, store.people.revokedWatchers)
        store.people.revoke(hisId)
        assertEquals(1, store.people.revokedWatchers)
        // It is still so after a restart.
        val next = phone.launch()
        ready(next)
        assertEquals(1, next.people.revokedWatchers)
        assertEquals(listOf(luca.contact.id, hisId), next.people.revoked)
        store.people.forget(hisId)
        assertEquals(0, store.people.revokedWatchers)
    }

    /** While this phone is paused it does not learn that they had stopped: only this answer tells. */
    @Test
    fun anInterruptionDuringMyPauseStartsANewTime() = runBlocking {
        val (pairing, store) = registered()
        store.people.put(Person(marco, Instant.ofEpochSecond(1_000), status = PeerStatus(SharingState.ACTIVE, since = 5), hasAgreed = true))
        server.answer(confirming(hisId), reply(200, """{"active":false}"""))
        pairing.confirm(marco)
        assertTrue(store.people[hisId]!!.since > Instant.now().minusSeconds(60))
    }

    /** Reading the code once more, while they still have to agree or while all is well, changes nothing. */
    @Test
    fun confirmingWithoutAnInterruptionKeepsTheTime() = runBlocking {
        val since = Instant.ofEpochSecond(1_000)
        val (pairing, store) = registered()
        for (status in listOf(null, PeerStatus(SharingState.PAUSED, since = 5))) {
            store.people.put(Person(marco, since, status = status, hasAgreed = status != null))
            pairing.confirm(marco)
            assertEquals(since, store.people[hisId]!!.since)
        }
    }

    @Test
    fun agreementIsReadAlsoWhileHidden() = runBlocking {
        val (pairing, _) = registered()
        fun item(mine: Boolean, theirs: Boolean) =
            reply(200, """{"now":5,"shares":[{"id":"${hisId.hex}","confirmedByMe":$mine,"confirmedByPeer":$theirs}]}""")
        server.answer("GET /v1/shares", item(true, false), item(false, true), item(true, true), reply(200, """{"now":5,"shares":[]}"""))
        assertEquals(listOf(false, false, true, false), List(4) { pairing.hasAgreed(hisId) })
    }

    /** The network can take a while to give up: the person must disappear before. */
    @Test
    fun leavingIsLocalAndImmediate() = runBlocking {
        val (pairing, store) = registered()
        pairing.confirm(marco)
        server.forget()
        pairing.leave(hisId)
        assertTrue(store.people.all.isEmpty())
        assertEquals(listOf(hisId), store.people.revoked)
        assertTrue(server.calls.isEmpty())
        pairing.finishRevocations()
        assertEquals(listOf(removing(hisId)), server.calls)
        assertTrue(store.people.revoked.isEmpty())
    }

    @Test
    fun oldPhoneIsDeletedAsSoonAsTheServerAnswers() = runBlocking {
        val old = ready(registered().second)
        phone.peopleFile.delete()
        val (pairing, again) = launch()
        again.load()
        server.isOffline = true
        pairing.deletePrevious()
        assertTrue(launch().first.hasPrevious)
        server.isOffline = false
        server.forget()
        launch().first.deletePrevious()
        assertEquals(listOf("DELETE /v1/devices/me"), server.calls)
        assertEquals(old.token.hex, server.requests.single().token)
        launch().first.deletePrevious()
        assertEquals(1, server.calls.size)
    }

    @Test
    fun oldPhoneAlreadyGoneIsForgotten() = runBlocking {
        registered()
        phone.peopleFile.delete()
        phone.launch().load()
        server.answer("DELETE /v1/devices/me", problem(401, "unauthorized"))
        launch().first.deletePrevious()
        assertTrue(phone.launch().previous.isEmpty())
    }

    @Test
    fun nobodyIsAddedWhenTheServerDoesNotAnswer() = runBlocking {
        val (pairing, store) = registered()
        server.isOffline = true
        assertProblem(PairingProblem.Server(ServerError.Unreachable)) { pairing.confirm(marco) }
        assertTrue(store.people.all.isEmpty())
    }

    @Test
    fun confirmingAgainKeepsWhatIsKnown() = runBlocking {
        val (pairing, store) = registered()
        pairing.confirm(marco)
        val received = Received(position(counter = 9), receivedAt = 5)
        store.people.change(hisId) { it.copy(lastCounter = 9, last = received) }
        val before = store.people[hisId]!!
        assertEquals(Scanned.Someone(marco, isKnown = true, sameName = null), pairing.scan(personCode(marco), "Anna"))
        pairing.confirm(PersonCard.of(marco.contact, "Papà", Platform.IOS)!!)
        val after = store.people[hisId]!!
        assertEquals("Papà", after.card.name)
        assertEquals(before.since, after.since)
        assertEquals(9, after.lastCounter)
        assertEquals(received, after.last)
    }

    /** The same request must go out again: the server recognises it only if nothing changed. */
    @Test
    fun lostAnswerCanBeRepeatedAfterARestart() = runBlocking {
        server.answer("POST /v1/devices", FakeServer.Reply.Lost, reply(200, ""))
        assertProblem(PairingProblem.Server(ServerError.Unreachable)) { launch().first.scan(firstCode, "Anna") }
        assertEquals(Scanned.Registered, launch().first.scan(firstCode, "Anna"))
        assertEquals(2, server.requests.size)
        assertEquals(server.requests[0].json, server.requests[1].json)
    }

    @Test
    fun expiredInviteAsksForAnotherCode() = runBlocking {
        server.answer("POST /v1/devices", problem(403, "invalid_invite"))
        assertProblem(PairingProblem.InviteExpired) { launch().first.scan(firstCode, "Anna") }
        assertFalse(ready(phone.launch()).isRegistered)
    }

    @Test
    fun aWrongFirstCodeCanBeCorrected() = runBlocking {
        server.answer("POST /v1/devices", problem(403, "invalid_invite"), reply(201, ""))
        assertProblem(PairingProblem.InviteExpired) { launch().first.scan(firstCode, "Anna") }
        val (pairing, store) = launch()
        assertEquals(Scanned.Registered, pairing.scan(PairingCode.First(otherServer, invite).text, "Anna"))
        assertEquals(otherServer, ready(store).server)
    }

    @Test
    fun codesThatCannotBeUsedSayWhy() = runBlocking {
        val (pairing, store) = registered()
        val mine = PersonCard.of(ready(store).identity.contact, "Anna", Platform.ANDROID)!!
        assertProblem(PairingProblem.OwnCode) { pairing.scan(personCode(mine), "Anna") }
        assertProblem(PairingProblem.OtherServer) { pairing.scan(personCode(marco, server = otherServer), "Anna") }
        assertProblem(PairingProblem.Code(PairingError.NOT_OURS)) { pairing.scan("ciao", "Anna") }
        assertTrue(server.calls.isEmpty())
    }

    @Test
    fun newPhoneNeedsACodeWithAnInvite() = runBlocking {
        assertProblem(PairingProblem.NeedsInvite) { launch().first.scan(personCode(marco, invite = null), "Anna") }
        assertIs<AccountState.New>(phone.launch().load())
        Unit
    }

    @Test
    fun registeredPhoneDoesNotUseTheInvite() = runBlocking {
        val (pairing, _) = registered()
        pairing.scan(personCode(marco), "Anna")
        pairing.scan(personCode(somebody(), invite = null), "Anna")
        assertTrue(server.calls.isEmpty())
    }

    @Test
    fun anotherKeyForTheSamePhoneIsRefused() = runBlocking {
        val (pairing, store) = registered()
        pairing.confirm(marco)
        val fake = PersonCard.of(Contact(hisId, Identity.create().publicKey), "Marco", Platform.IOS)!!
        assertProblem(PairingProblem.KeyChanged("Marco")) { pairing.scan(personCode(fake), "Anna") }
        assertEquals(listOf(marco), store.people.all.map { it.card })
    }

    @Test
    fun newPhoneOfSomebodyKnownReplacesTheOldOneOnlyWhenAsked() = runBlocking {
        val (pairing, store) = registered()
        val new = somebody("marco")
        pairing.confirm(marco)
        val scanned = assertIs<Scanned.Someone>(pairing.scan(personCode(new), "Anna"))
        assertEquals(marco, scanned.sameName?.card)
        assertEquals(1, store.people.all.size)
        pairing.confirm(new, replacing = hisId)
        assertEquals(listOf(new), store.people.all.map { it.card })
        assertEquals(listOf(removing(hisId), confirming(new.contact.id)), server.calls.takeLast(2))
    }

    @Test
    fun myCodeCarriesAFreshInvite() = runBlocking {
        val (pairing, store) = registered()
        val code = pairing.myCode()
        assertEquals(testServer, code.server)
        assertEquals("ab".repeat(32), code.invite?.hex)
        assertEquals(PersonCard.of(ready(store).identity.contact, "Anna", Platform.ANDROID), code.card)
    }

    @Test
    fun revokingWithoutNetworkIsFinishedLater() = runBlocking {
        val (pairing, store) = registered()
        pairing.confirm(marco)
        server.isOffline = true
        assertProblem(PairingProblem.Server(ServerError.Unreachable)) { pairing.revoke(hisId) }
        assertTrue(store.people.all.isEmpty())
        assertEquals(listOf(hisId), store.people.revoked)

        server.isOffline = false
        server.forget()
        val (again, reopened) = launch()
        again.finishRevocations()
        assertEquals(listOf(removing(hisId)), server.calls)
        assertTrue(reopened.people.revoked.isEmpty())
    }

    @Test
    fun revokingSomebodyAlreadyGoneIsDone() = runBlocking {
        val (pairing, store) = registered()
        pairing.confirm(marco)
        server.answer(removing(hisId), problem(404, "not_found"))
        pairing.revoke(hisId)
        assertTrue(store.people.revoked.isEmpty())
    }

    /** Otherwise the goodbye, arriving late, would undo the new agreement. */
    @Test
    fun oldGoodbyeReachesTheServerBeforeANewAgreement() = runBlocking {
        val (pairing, _) = registered()
        pairing.confirm(marco)
        server.isOffline = true
        assertFailsWith<PairingProblem> { pairing.revoke(hisId) }
        assertProblem(PairingProblem.Server(ServerError.Unreachable)) { pairing.confirm(marco) }
        server.isOffline = false
        server.forget()
        pairing.confirm(marco)
        assertEquals(listOf(removing(hisId), confirming(hisId)), server.calls)
    }

    @Test
    fun unknownTokenAsksForANewInviteAndKeepsTheIdentity() = runBlocking {
        val (pairing, store) = registered()
        val id = ready(store).identity.id
        server.answer("POST /v1/invites", problem(401, "unauthorized"))
        assertProblem(PairingProblem.NotRegistered) { pairing.myCode() }
        assertFalse(ready(store).isRegistered)
        pairing.scan(personCode(marco), "Anna")
        assertEquals(id, ready(store).identity.id)
        assertTrue(ready(store).isRegistered)
    }

    /** Whoever is already here belongs to the first server. */
    @Test
    fun aForgottenPhoneDoesNotChangeServerSilently() = runBlocking {
        val (pairing, store) = registered()
        pairing.confirm(marco)
        store.change { it.copy(isRegistered = false) }
        assertProblem(PairingProblem.OtherServer) { pairing.scan(personCode(somebody(), server = otherServer), "Anna") }
        assertEquals(1, store.people.all.size)
    }

    @Test
    fun lockedPhoneDoesNothing() = runBlocking {
        registered()
        phone.vault.isLocked = true
        assertProblem(PairingProblem.Storage) { launch().first.scan(firstCode, "Anna") }
        assertTrue(server.calls.isEmpty())
    }
}
