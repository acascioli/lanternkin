package message

import java.nio.ByteBuffer

/** Position messages as described in protocol/README.md. */
object PositionMessage {
    const val SIZE = 136

    private const val PLAIN_SIZE = 96
    private const val VERSION: Byte = 1
    private const val POSITION_KIND: Byte = 1
    private const val UNKNOWN_BATTERY = 255
    private const val NO_FIGURE = 0

    /** @throws MessageException when a value is out of range or the recipient's key cannot be used. */
    fun seal(position: Position, from: Identity, to: Contact): ByteArray {
        if (!position.isValid) throw MessageException(MessageError.INVALID)
        // ByteBuffer is big endian by default; the bytes left over stay zero.
        val plain = ByteBuffer.allocate(PLAIN_SIZE)
            .put(VERSION)
            .put(POSITION_KIND)
            .put(if (position.isMoving) 1 else 0)
            .put((position.battery ?: UNKNOWN_BATTERY).toByte())
            .put(from.id.toByteArray())
            .put(to.id.toByteArray())
            .putLong(position.counter)
            .putLong(position.fixedAt)
            .putLong(position.sentAt)
            .putInt(position.latE7)
            .putInt(position.lonE7)
            .putInt(position.accuracyM.toInt())
            .put((position.figure ?: NO_FIGURE).toByte())
        return Sodium.seal(plain.array(), to.publicKey, from.secretKey) ?: throw MessageException(MessageError.DAMAGED)
    }

    /**
     * [lastCounter] is the counter of the last message accepted from this sender, or -1.
     *
     * @throws MessageException when the message must be discarded.
     */
    fun open(box: ByteArray, from: Contact, to: Identity, lastCounter: Long): Position {
        if (box.size != SIZE) throw MessageException(MessageError.DAMAGED)
        val plain = Sodium.open(box, from.publicKey, to.secretKey) ?: throw MessageException(MessageError.DAMAGED)

        val buffer = ByteBuffer.wrap(plain)
        if (buffer.get() != VERSION || buffer.get() != POSITION_KIND) throw MessageException(MessageError.UNSUPPORTED)
        val state = buffer.get().toInt()
        val battery = buffer.get().toInt() and 0xFF
        if (buffer.deviceId() != from.id || buffer.deviceId() != to.id) throw MessageException(MessageError.MISDIRECTED)
        val position = Position(
            isMoving = state == 1,
            battery = battery.takeIf { it != UNKNOWN_BATTERY },
            counter = buffer.getLong(),
            fixedAt = buffer.getLong(),
            sentAt = buffer.getLong(),
            latE7 = buffer.getInt(),
            lonE7 = buffer.getInt(),
            accuracyM = buffer.getInt().toLong() and 0xFFFF_FFFFL,
            figure = (buffer.get().toInt() and 0xFF).takeIf { it != NO_FIGURE },
        )
        if (state !in 0..1 || !position.isValid) throw MessageException(MessageError.INVALID)
        if (position.counter <= lastCounter) throw MessageException(MessageError.REPLAYED)
        return position
    }

    private fun ByteBuffer.deviceId() = DeviceId.fromBytes(ByteArray(DeviceId.SIZE).also { get(it) })
}
