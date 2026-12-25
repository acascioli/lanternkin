package message

import java.io.File
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNotEquals
import kotlin.test.assertNull
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

class PositionMessageTest {
    private val file = Json.parseToJsonElement(File(System.getProperty("vectors")).readText()).jsonObject
    private val parties = file.getValue("parties").jsonObject

    private fun JsonObject.text(key: String) = getValue(key).jsonPrimitive.content

    private fun identity(name: String) = parties.getValue(name).jsonObject.let {
        Identity(DeviceId.fromHex(it.text("id"))!!, it.text("public").hexToByteArray(), it.text("secret").hexToByteArray())
    }

    private fun open(vector: JsonObject) = PositionMessage.open(
        vector.text("box").hexToByteArray(),
        from = identity(vector.text("sender")).contact,
        to = identity(vector.text("reader")),
        lastCounter = vector.text("lastCounter").toLong(),
    )

    @Test
    fun `opens every valid vector`() {
        val vectors = file.getValue("valid").jsonArray.map { it.jsonObject }
        assertEquals(8, vectors.size)
        for (vector in vectors) {
            val fields = vector.getValue("fields").jsonObject
            val expected = Position(
                isMoving = fields.getValue("moving").jsonPrimitive.boolean,
                battery = fields.text("battery").toInt().takeIf { it != 255 },
                counter = fields.text("counter").toLong(),
                fixedAt = fields.text("fixedAt").toLong(),
                sentAt = fields.text("sentAt").toLong(),
                latE7 = fields.text("latE7").toInt(),
                lonE7 = fields.text("lonE7").toInt(),
                accuracyM = fields.text("accuracyM").toLong(),
                figure = fields.text("figure").toInt().takeIf { it != 0 },
            )
            assertEquals(expected, open(vector), vector.text("name"))
        }
    }

    @Test
    fun `rejects every invalid vector for the right reason`() {
        val vectors = file.getValue("invalid").jsonArray.map { it.jsonObject }
        assertEquals(22, vectors.size)
        for (vector in vectors) {
            val failure = assertFailsWith<MessageException>(vector.text("name")) { open(vector) }
            assertEquals(vector.text("error"), failure.error.name.lowercase(), vector.text("name"))
        }
    }

    private val sample = Position(true, 42, 7, 1_800_000_000, 1_800_000_001, 1_234_567, -7_654_321, 12, figure = 5)

    @Test
    fun `a sealed message opens on the other side`() {
        val alice = Identity.create()
        val bob = Identity.create()
        val box = PositionMessage.seal(sample, alice, bob.contact)
        assertEquals(136, box.size)
        assertEquals(sample, PositionMessage.open(box, alice.contact, bob, lastCounter = 6))
    }

    @Test
    fun `every seal uses a new nonce`() {
        val alice = Identity.create()
        val bob = Identity.create()
        val first = PositionMessage.seal(sample, alice, bob.contact)
        val second = PositionMessage.seal(sample, alice, bob.contact)
        assertFalse(first.take(24) == second.take(24))
    }

    @Test
    fun `seal refuses values that nobody would accept`() {
        val alice = Identity.create()
        val bob = Identity.create()
        for (bad in listOf(sample.copy(battery = 101), sample.copy(battery = -1), sample.copy(accuracyM = -1), sample.copy(accuracyM = 1L shl 32), sample.copy(figure = 256))) {
            val failure = assertFailsWith<MessageException> { PositionMessage.seal(bad, alice, bob.contact) }
            assertEquals(MessageError.INVALID, failure.error)
        }
    }

    @Test
    fun `keys of the wrong size are refused`() {
        val alice = Identity.create()
        for (size in listOf(0, 31, 33)) {
            assertFailsWith<IllegalArgumentException> { Contact(alice.id, ByteArray(size)) }
            assertFailsWith<IllegalArgumentException> { Identity(alice.id, ByteArray(size), alice.secretKey) }
            assertFailsWith<IllegalArgumentException> { Identity(alice.id, alice.publicKey, ByteArray(size)) }
        }
    }

    @Test
    fun `an unusable key is reported like any other failure`() {
        val alice = Identity.create()
        val nobody = Contact(Identity.create().id, ByteArray(32))
        val failure = assertFailsWith<MessageException> { PositionMessage.seal(sample, alice, nobody) }
        assertEquals(MessageError.DAMAGED, failure.error)
        val box = PositionMessage.seal(sample, alice, alice.contact)
        val refused = assertFailsWith<MessageException> { PositionMessage.open(box, nobody, alice, lastCounter = -1) }
        assertEquals(MessageError.DAMAGED, refused.error)
    }

    @Test
    fun `new identities differ`() {
        val a = Identity.create()
        val b = Identity.create()
        assertNotEquals(a.id, b.id)
        assertFalse(a.publicKey.contentEquals(b.publicKey))
    }

    @Test
    fun `an identity does not print its secret key`() {
        val identity = Identity.create()
        assertFalse(identity.toString().contains(identity.secretKey.toHexString()))
    }

    @Test
    fun `a device id is sixteen bytes in lowercase hex`() {
        val id = DeviceId.fromHex("ab".repeat(16))!!
        assertEquals("ab".repeat(16), id.hex)
        assertContentEquals(ByteArray(16) { 0xAB.toByte() }, id.toByteArray())
        assertNull(DeviceId.fromHex("AB".repeat(16)))
        assertNull(DeviceId.fromHex("ab".repeat(15)))
        assertNull(DeviceId.fromHex("zz".repeat(16)))
    }

    @Test
    fun `one changed bit is enough to refuse`() {
        val vector = file.getValue("valid").jsonArray[0].jsonObject
        val box = vector.text("box").hexToByteArray()
        for (bit in 0 until box.size * 8) {
            val spoiled = box.copyOf()
            spoiled[bit / 8] = (spoiled[bit / 8].toInt() xor (1 shl bit % 8)).toByte()
            val problem = assertFailsWith<MessageException> {
                PositionMessage.open(spoiled, identity(vector.text("sender")).contact, identity(vector.text("reader")), -1)
            }
            assertEquals(MessageError.DAMAGED, problem.error)
        }
    }
}
