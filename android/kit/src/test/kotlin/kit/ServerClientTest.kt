package kit

import kit.FakeServer.Companion.problem
import kit.FakeServer.Companion.reply
import kotlinx.coroutines.runBlocking
import message.DeviceId
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNull
import kotlin.test.assertTrue

class ServerClientTest {
    private val server = FakeServer()
    private val token = Secret.random()
    private val client = ServerClient(testServer, token, server)
    private val id = DeviceId.fromHex("0a".repeat(16))!!
    private val invite = Secret.random()

    @Test
    fun everyProblemHasItsMeaning() = runBlocking {
        val problems = listOf(
            Triple(400, """{"error":"bad_request"}""", ServerError.Refused("bad_request")),
            Triple(401, """{"error":"unauthorized"}""", ServerError.Unauthorized),
            Triple(403, """{"error":"invalid_invite"}""", ServerError.InvalidInvite),
            Triple(404, """{"error":"not_found"}""", ServerError.NotFound),
            Triple(409, """{"error":"device_exists"}""", ServerError.DeviceExists),
            Triple(409, """{"error":"out_of_order","last":77}""", ServerError.OutOfOrder(77)),
            // Counting on from these would stop the app, or be refused by every server for ever.
            Triple(409, """{"error":"out_of_order","last":9223372036854775807}""", ServerError.Broken),
            Triple(409, """{"error":"out_of_order","last":9007199254740991}""", ServerError.Broken),
            Triple(409, """{"error":"out_of_order","last":-1}""", ServerError.Broken),
            Triple(409, """{"error":"out_of_order"}""", ServerError.Broken),
            Triple(409, """{"error":"not_active"}""", ServerError.NotActive),
            Triple(413, """{"error":"too_large"}""", ServerError.Refused("too_large")),
            Triple(500, """{"error":"internal"}""", ServerError.Broken),
            Triple(502, "", ServerError.Broken),
            Triple(404, "<html>", ServerError.Broken),
            Triple(301, "", ServerError.Broken),
        )
        for ((status, body, expected) in problems) {
            server.answer("PUT /v1/status", reply(status, body))
            assertEquals(expected, assertFailsWith<ServerError>(body) { client.declare(DeclaredStatus.Active, order = 1) })
        }
    }

    @Test
    fun noNetworkIsUnreachable() = runBlocking {
        server.isOffline = true
        assertEquals(ServerError.Unreachable, assertFailsWith<ServerError> { client.newInvite() })
    }

    @Test
    fun strangeAnswersAreNotTrusted() = runBlocking {
        for (body in listOf("", "{}", """{"invite":"00"}""")) {
            server.answer("POST /v1/invites", reply(201, body))
            assertEquals(ServerError.Broken, assertFailsWith<ServerError> { client.newInvite() })
        }
    }

    @Test
    fun aListWithAStrangeItemIsNotTrusted() = runBlocking {
        server.answer("GET /v1/shares", reply(200, """{"shares":[{"id":"zz","confirmedByMe":true,"confirmedByPeer":true}]}"""))
        assertEquals(ServerError.Broken, assertFailsWith<ServerError> { client.shares() })
        server.answer("GET /v1/positions", reply(200, """{"now":1,"self":{"state":"asleep","since":1},"peers":[]}"""))
        assertEquals(ServerError.Broken, assertFailsWith<ServerError> { client.positions() })
        Unit
    }

    @Test
    fun requestsFollowTheContract() = runBlocking {
        client.declare(DeclaredStatus.Paused(seconds = 60), order = 5)
        client.declare(DeclaredStatus.Paused(seconds = null), order = 6)
        client.send(mapOf(id to byteArrayOf(1, 2, 3)), order = 7)
        assertTrue(server.requests.all { it.token == token.hex })
        assertEquals(json("""{"order":5,"state":"paused","seconds":60}"""), server.requests[0].json)
        assertEquals(json("""{"order":6,"state":"paused"}"""), server.requests[1].json)
        assertEquals(json("""{"order":7,"positions":[{"to":"${id.hex}","box":"AQID"}]}"""), server.requests[2].json)
    }

    @Test
    fun registrationCarriesNoToken() = runBlocking {
        client.register(id, invite)
        assertNull(server.requests[0].token)
        assertEquals(json("""{"id":"${id.hex}","invite":"${invite.hex}","token":"${token.hex}"}"""), server.requests[0].json)
    }

    @Test
    fun positionsAreRead() = runBlocking {
        server.answer(
            "GET /v1/positions",
            reply(
                200,
                """{"now":100,"self":{"state":"active","since":1},"new":true,"peers":[
                {"id":"${id.hex}","state":"paused","since":50,"until":90},
                {"id":"${id.hex}","state":"active","since":60,"box":"AQID","receivedAt":95}]}""",
            ),
        )
        val found = client.positions()
        assertEquals(100, found.now)
        assertEquals(PeerStatus(SharingState.ACTIVE, 1), found.me)
        assertEquals(PeerStatus(SharingState.PAUSED, 50, until = 90), found.peers[0].status)
        assertNull(found.peers[0].box)
        assertEquals(PeerStatus(SharingState.ACTIVE, 60), found.peers[1].status)
        assertContentEquals(byteArrayOf(1, 2, 3), found.peers[1].box)
        assertEquals(95, found.peers[1].receivedAt)
    }

    @Test
    fun theAnswerToARequestIsReadForEveryPerson() = runBlocking {
        val (anna, marco, luca) = listOf("01", "02", "03").map { DeviceId.fromHex(it.repeat(16))!! }
        server.answer(
            "POST /v1/asks",
            reply(
                200,
                """{"now":700,"asks":[{"id":"${anna.hex}","result":"sent","askedAt":700},
                {"id":"${marco.hex}","result":"unavailable"},{"id":"${luca.hex}","result":"something new"}]}""",
            ),
        )
        val answer = client.ask(listOf(anna, marco, luca), alert = false)
        assertEquals(700, answer.now)
        assertEquals(
            listOf(
                AskAnswer(anna, AskAnswer.Result.SENT, 700), AskAnswer(marco, AskAnswer.Result.UNAVAILABLE, null),
                AskAnswer(luca, AskAnswer.Result.FAILED, null),
            ),
            answer.asks,
        )
        assertEquals(json("""{"ids":["${anna.hex}","${marco.hex}","${luca.hex}"],"alert":false}"""), server.requests[0].json)
    }

    /** The button is shown only where it can work, and finding out must wake nobody. */
    @Test
    fun findsOutWhetherTheServerCanAsk() = runBlocking {
        server.answer("POST /v1/asks", problem(400, "bad_request"))
        assertEquals(true, client.canAsk())
        assertEquals(json("""{"ids":[],"alert":false}"""), server.requests[0].json)
        server.answer("POST /v1/asks", problem(404, "not_found"))
        assertEquals(false, client.canAsk())
        server.answer("POST /v1/asks", problem(503, "busy"))
        assertEquals(null, client.canAsk())
    }

    /** The server of version 0.2 does not know the call. */
    @Test
    fun anOldServerIsRecognised() = runBlocking {
        server.answer("POST /v1/asks", problem(404, "not_found"))
        assertEquals(ServerError.NotFound, assertFailsWith<ServerError> { client.ask(listOf(id), alert = true) })
    }
}
