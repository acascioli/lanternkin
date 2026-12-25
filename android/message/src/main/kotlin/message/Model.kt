package message

/** Random name of a phone: 16 bytes, written as lowercase hex. */
@JvmInline
value class DeviceId private constructor(val hex: String) {
    fun toByteArray(): ByteArray = hex.hexToByteArray()

    companion object {
        const val SIZE = 16
        private val FORMAT = Regex("[0-9a-f]{32}")

        fun fromHex(hex: String): DeviceId? = if (FORMAT.matches(hex)) DeviceId(hex) else null

        fun fromBytes(bytes: ByteArray): DeviceId {
            require(bytes.size == SIZE)
            return DeviceId(bytes.toHexString())
        }
    }
}

private const val KEY_SIZE = 32

/**
 * Another phone, as read from its QR code.
 *
 * @throws IllegalArgumentException when the key is not 32 bytes long.
 */
class Contact(val id: DeviceId, val publicKey: ByteArray) {
    init {
        require(publicKey.size == KEY_SIZE)
    }

    override fun equals(other: Any?) = other is Contact && id == other.id && publicKey.contentEquals(other.publicKey)
    override fun hashCode() = id.hashCode()
}

/** This phone. The secret key must never leave it: not a data class, so that it is never printed. */
class Identity(val id: DeviceId, val publicKey: ByteArray, val secretKey: ByteArray) {
    init {
        require(publicKey.size == KEY_SIZE && secretKey.size == KEY_SIZE)
    }

    val contact get() = Contact(id, publicKey)

    companion object {
        fun create(): Identity {
            val keys = Sodium.newKeyPair()
            return Identity(DeviceId.fromBytes(Sodium.random(DeviceId.SIZE)), keys.publicKey, keys.secretKey)
        }
    }
}

data class Position(
    val isMoving: Boolean,
    /** 0-100, or null when unknown. */
    val battery: Int?,
    val counter: Long,
    /** Unix seconds. */
    val fixedAt: Long,
    val sentAt: Long,
    /** Ten-millionths of a degree. */
    val latE7: Int,
    val lonE7: Int,
    val accuracyM: Long,
    /** The number of the figure that stands for the sender, or null for none. It can be one that this version does not know. */
    val figure: Int? = null,
) {
    internal val isValid
        get() = (battery ?: 0) in 0..100 && counter >= 0 && accuracyM in 0..0xFFFF_FFFFL && (figure ?: 0) in 0..255 &&
            latE7 in -900_000_000..900_000_000 && lonE7 in -1_800_000_000..1_800_000_000
}

enum class MessageError {
    /** Wrong length, altered, sealed with another key, or a key that cannot be used. */
    DAMAGED,

    /** Written by a newer app. */
    UNSUPPORTED,

    /** Authentic, but names a different sender or recipient. */
    MISDIRECTED,
    INVALID,

    /** Not newer than the last one accepted. */
    REPLAYED,
}

class MessageException(val error: MessageError) : Exception(error.name)
