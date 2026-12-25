package kit

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import message.Contact
import message.DeviceId
import java.io.File
import kotlin.random.Random
import kotlin.test.AfterTest
import kotlin.test.BeforeTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNotEquals
import kotlin.test.assertNull

@Serializable
private class VectorFile(val valid: List<Vector>, val invalid: List<Vector>) {
    @Serializable
    class Fields(
        val kind: String, val server: String, val invite: String? = null, val id: String? = null,
        val key: String? = null, val platform: String? = null, val person: String? = null,
    )

    @Serializable
    class Vector(val name: String, val text: String, val fields: Fields? = null, val error: String? = null)
}

private fun code(fields: VectorFile.Fields): PairingCode {
    val server = ServerAddress.parse(fields.server)!!
    val invite = fields.invite?.let { Secret.fromHex(it)!! }
    if (fields.kind == "first") return PairingCode.First(server, invite!!)
    val contact = Contact(DeviceId.fromHex(fields.id!!)!!, fields.key!!.hexToByteArray())
    val platform = Platform.entries.first { it.code == fields.platform }
    return PairingCode.Someone(server, invite, PersonCard.of(contact, fields.person!!, platform)!!)
}

class PairingCodeTest {
    private val vectors = Json.decodeFromString<VectorFile>(File(System.getProperty("pairingVectors")).readText())

    @BeforeTest
    fun accept() {
        ServerAddress.acceptsThisMachine = true
    }

    @AfterTest
    fun refuse() {
        ServerAddress.acceptsThisMachine = false
    }

    /** Whatever the camera reads, the app goes on: a code is understood whole or refused. */
    @Test
    fun spoiledCodesAreReadWholeOrRefused() {
        // Always the same numbers, so that a failure can be repeated.
        val random = Random(1)
        val pieces = listOf("%", "%0", "%ff", "%00", "&", "=", "?", "+", "é", "\u202E", "\u0000", "v=1", "https://", "-1", "99999999999999999999")
        repeat(20_000) {
            val text = StringBuilder(vectors.valid.random(random).text)
            repeat(random.nextInt(1, 5)) {
                val place = random.nextInt(text.length)
                when (random.nextInt(3)) {
                    0 -> text.deleteCharAt(place)
                    1 -> text.insert(place, pieces.random(random))
                    else -> text.setCharAt(place, random.nextInt(32, 127).toChar())
                }
            }
            val code = try {
                PairingCode.parse(text.toString())
            } catch (_: PairingCodeException) {
                return@repeat
            }
            assertEquals(code, PairingCode.parse(code.text), text.toString())
        }
    }

    @Test
    fun vectorFileIsComplete() {
        assertEquals(7, vectors.valid.size)
        assertEquals(30, vectors.invalid.size)
    }

    @Test
    fun validCodesAreReadAndWritten() {
        for (vector in vectors.valid) {
            val expected = code(vector.fields!!)
            assertEquals(expected, PairingCode.parse(vector.text), vector.name)
            assertEquals(vector.text, expected.text, vector.name)
        }
    }

    @Test
    fun invalidCodesSayWhatIsWrong() {
        for (vector in vectors.invalid) {
            val error = assertFailsWith<PairingCodeException>(vector.name) { PairingCode.parse(vector.text) }.error
            assertEquals(vector.error, error.code, vector.name)
        }
    }

    @Test
    fun unknownFieldsAreIgnored() {
        val text = vectors.valid[0].text
        assertEquals(PairingCode.parse(text), PairingCode.parse("$text&z=1"))
    }

    @Test
    fun typedNamesAreCleaned() {
        assertEquals("Anna", PersonCard.cleanName("  Anna "))
        assertEquals("Anna Marco", PersonCard.cleanName("Anna\nMarco"))
        assertNull(PersonCard.cleanName(" \t "))
        assertEquals("è".repeat(40), PersonCard.cleanName("è".repeat(60)))
    }

    /** A family emoji is seven code points: cutting it in half would leave a different picture. */
    @Test
    fun longNamesAreCutBetweenCharacters() {
        val family = "\uD83D\uDC68\u200D\uD83D\uDC69\u200D\uD83D\uDC67\u200D\uD83D\uDC66"
        assertEquals("a".repeat(38), PersonCard.cleanName("a".repeat(38) + family))
    }

    @Test
    fun onlyTestBuildsAcceptThisMachine() {
        for (address in listOf("http://localhost:8788", "http://127.0.0.1:8788")) {
            ServerAddress.acceptsThisMachine = true
            assertEquals(address, ServerAddress.parse(address)?.text)
            ServerAddress.acceptsThisMachine = false
            assertNull(ServerAddress.parse(address))
        }
    }

    @Test
    fun serverAddressesAreComparedWithoutCase() {
        assertEquals(ServerAddress.parse("https://example.org"), ServerAddress.parse("https://Example.org"))
        for (wrong in listOf("https://example.org/", "https://example.org?x", "https://example.org:0", "https://a@example.org")) {
            assertNull(ServerAddress.parse(wrong), wrong)
        }
    }

    @Test
    fun secretsAreRandomAndNeverPrinted() {
        val secret = Secret.random()
        assertNotEquals(secret, Secret.random())
        assertEquals(64, secret.hex.length)
        assertNull(Secret.fromHex("A".repeat(64)))
        assertEquals("Secret", "$secret")
    }
}
