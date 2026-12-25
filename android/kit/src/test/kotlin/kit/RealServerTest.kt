package kit

import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeoutOrNull
import message.PositionMessage
import org.junit.jupiter.api.Assumptions.assumeTrue
import java.io.File
import java.io.IOException
import java.net.ServerSocket
import java.net.Socket
import java.nio.file.Files
import kotlin.concurrent.thread
import kotlin.test.AfterTest
import kotlin.test.BeforeTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertIs
import kotlin.test.assertNull
import kotlin.test.assertTrue

private val go = listOf("/opt/homebrew/bin/go", "/usr/local/go/bin/go", "/usr/local/bin/go", "/usr/bin/go")
    .firstOrNull { File(it).canExecute() }

/** The server of this repository, with an empty database, on a free port. */
private class LocalServer : AutoCloseable {
    private val home: File = Files.createTempDirectory("server").toFile()
    private val port = ServerSocket(0).use { it.localPort }
    private val process: Process
    val address = ServerAddress.parse("http://127.0.0.1:$port")!!

    init {
        val build = ProcessBuilder(go, "build", "-o", File(home, "server").path, ".")
            .directory(File(System.getProperty("server"))).inheritIO().start()
        check(build.waitFor() == 0)
        process = command("serve", "LISTEN" to "127.0.0.1:$port").start()
        check((1..100).any { isOpen().also { open -> if (!open) Thread.sleep(50) } }) { "The server does not start" }
    }

    private fun isOpen() = try {
        Socket("127.0.0.1", port).close()
        true
    } catch (_: IOException) {
        false
    }

    fun firstInvite(): Secret {
        val text = command("invite").start().inputStream.bufferedReader().readText()
        return Secret.fromHex(text.take(64))!!
    }

    private fun command(name: String, vararg settings: Pair<String, String>) =
        ProcessBuilder(File(home, "server").path, name).apply {
            environment() += settings.toMap() + ("DATABASE" to File(home, "test.db").path)
        }

    override fun close() {
        process.destroy()
        process.waitFor()
        home.deleteRecursively()
    }
}

class RealServerTest {
    private val anna = Phone()
    private val marco = Phone()

    @BeforeTest
    fun accept() {
        ServerAddress.acceptsThisMachine = true
    }

    @AfterTest
    fun clean() {
        ServerAddress.acceptsThisMachine = false
        anna.close()
        marco.close()
    }

    @Test
    fun twoPhonesPairShareAndSayGoodbye() = runBlocking {
        assumeTrue(go != null, "Go is not installed")
        LocalServer().use { server ->
            val annaStore = anna.launch()
            val marcoStore = marco.launch()
            val annaPairing = Pairing(annaStore)
            val marcoPairing = Pairing(marcoStore)

            assertEquals(Scanned.Registered, annaPairing.scan(PairingCode.First(server.address, server.firstInvite()).text, "Anna"))
            val annaCard = assertIs<Scanned.Someone>(marcoPairing.scan(annaPairing.myCode().text, "Marco")).card
            assertEquals("Anna", annaCard.name)
            assertFalse(marcoPairing.confirm(annaCard))
            val marcoCard = assertIs<Scanned.Someone>(annaPairing.scan(marcoPairing.myCode().text, "Anna")).card
            assertTrue(annaPairing.confirm(marcoCard))

            // Anna sends, Marco reads.
            val annaAccount = ready(annaStore)
            val marcoAccount = ready(marcoStore)
            val annaClient = ServerClient(server.address, annaAccount.token)
            val marcoClient = ServerClient(server.address, marcoAccount.token)
            val order = annaStore.nextOrder()
            val sent = position(counter = order)
            val box = PositionMessage.seal(sent, annaAccount.identity, marcoCard.contact)
            assertTrue(annaClient.send(mapOf(marcoCard.contact.id to box), order).isEmpty())
            val peer = marcoClient.positions().peers.single()
            assertEquals(annaCard.contact.id, peer.id)
            assertEquals(sent, PositionMessage.open(peer.box!!, annaCard.contact, marcoAccount.identity, lastCounter = -1))

            assertEquals(
                ServerError.OutOfOrder(order),
                assertFailsWith<ServerError> { annaClient.declare(DeclaredStatus.Active, order = 1) },
            )
            annaClient.declare(DeclaredStatus.Paused(seconds = 60), annaStore.nextOrder())
            assertEquals(
                ServerError.NotActive,
                assertFailsWith<ServerError> { annaClient.send(mapOf(marcoCard.contact.id to box), annaStore.nextOrder()) },
            )
            assertEquals(SharingState.PAUSED, marcoClient.positions().peers.single().status.state)
            val stranger = ServerClient(server.address, Secret.random())
            assertEquals(ServerError.Unauthorized, assertFailsWith<ServerError> { stranger.positions() })

            marcoPairing.revoke(annaCard.contact.id)
            assertTrue(annaClient.shares().isEmpty())
            assertTrue(marcoStore.people.all.isEmpty())
        }
    }
}

/** The real connection against servers that misbehave. */
class NetworkTest {
    private val socket = ServerSocket(0)
    private val address = "http://127.0.0.1:${socket.localPort}/v1/shares"

    @AfterTest
    fun clean() = socket.close()

    /** Answers every connection with the same words, and tells what it read. */
    private fun answer(text: String, seen: MutableList<String> = mutableListOf()) = thread(isDaemon = true) {
        try {
            while (true) socket.accept().use { connection ->
                val lines = connection.getInputStream().bufferedReader()
                generateSequence(lines::readLine).takeWhile { it.isNotEmpty() }.forEach { seen += it }
                connection.getOutputStream().write(text.toByteArray())
            }
        } catch (_: IOException) {
            // The test is over.
        }
    }

    /** The token must not follow it. */
    @Test
    fun aRedirectIsNotFollowed() = runBlocking {
        val seen = mutableListOf<String>()
        answer("HTTP/1.1 302 Found\r\nLocation: $address/elsewhere\r\nContent-Length: 0\r\nConnection: close\r\n\r\n", seen)
        assertEquals(302, Network.send(Request("GET", address, token = "abc")).status)
        assertEquals(1, seen.count { it.startsWith("GET") })
        assertTrue("Authorization: Bearer abc" in seen)
    }

    @Test
    fun theBodyOfAnErrorIsRead() = runBlocking {
        answer("HTTP/1.1 409 Conflict\r\nContent-Length: 5\r\nConnection: close\r\n\r\nhello")
        val answer = Network.send(Request("PUT", address, token = null, body = "{}".toByteArray()))
        assertEquals(409, answer.status)
        assertEquals("hello", answer.body.decodeToString())
    }

    /** A pause cannot wait for a server that never answers. */
    @Test
    fun aRequestCanBeStoppedAtOnce() = runBlocking {
        val accepted = thread(isDaemon = true) { runCatching { socket.accept() } }
        val before = System.nanoTime()
        assertNull(withTimeoutOrNull(300) { Network.send(Request("GET", address, token = null)) })
        assertTrue(System.nanoTime() - before < 5_000_000_000)
        accepted.join(2_000)
        assertFalse(accepted.isAlive)
    }
}
