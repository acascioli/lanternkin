package kit

import message.Contact
import message.DeviceId
import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException
import java.security.SecureRandom
import java.text.BreakIterator
import java.util.Base64

enum class Platform(val code: String) { IOS("ios"), ANDROID("android") }

/** [code] is the name in protocol/README.md. */
enum class PairingError(val code: String) {
    NOT_OURS("notPorchlight"), NEWER_VERSION("newerVersion"), DAMAGED("damaged"),
}

class PairingCodeException(val error: PairingError) : Exception(error.code)

/** 32 random bytes, written as lowercase hex: an invite or an access token. */
@JvmInline
value class Secret private constructor(val hex: String) {
    /** Never the value: it could end up in a log. */
    override fun toString() = "Secret"

    companion object {
        private const val SIZE = 32
        private val FORMAT = Regex("[0-9a-f]{64}")
        private val source = SecureRandom()

        fun fromHex(hex: String): Secret? = if (FORMAT.matches(hex)) Secret(hex) else null
        fun random() = Secret(ByteArray(SIZE).also(source::nextBytes).toHexString())
    }
}

/** `https://`, a name, perhaps a port, and nothing else. */
@JvmInline
value class ServerAddress private constructor(val text: String) {
    companion object {
        private val FORMAT = Regex("(https?)://([a-z0-9._-]+)(?::([1-9][0-9]{0,4}))?")
        private val THIS_MACHINE = setOf("localhost", "127.0.0.1")

        /** Plain http to the computer where a test runs. Only test builds turn it on. */
        @Volatile
        var acceptsThisMachine = false

        /** The piece of map inside the app. The styles ask for the same files as on a server. */
        val DEMO = ServerAddress("asset:/")

        fun parse(text: String): ServerAddress? {
            val clean = text.lowercase()
            val (scheme, host, port) = FORMAT.matchEntire(clean)?.destructured ?: return null
            if (port.isNotEmpty() && port.toInt() > 65_535) return null
            val isAllowed = scheme == "https" || acceptsThisMachine && host in THIS_MACHINE
            return if (isAllowed) ServerAddress(clean) else null
        }
    }
}

/** What a person's code says about them. */
@ConsistentCopyVisibility
data class PersonCard private constructor(val contact: Contact, val name: String, val platform: Platform) {
    companion object {
        private const val LONGEST_NAME = 40

        /** Returns null when the name could not have been written by [cleanName]. */
        fun of(contact: Contact, name: String, platform: Platform): PersonCard? {
            val isClean = name.length() in 1..LONGEST_NAME && name == name.trim() && name.codePoints().noneMatch(::isControl)
            return if (isClean) PersonCard(contact, name, platform) else null
        }

        /** Turns what was typed into a name that every phone accepts. */
        fun cleanName(typed: String): String? {
            val spaced = buildString { typed.codePoints().forEach { appendCodePoint(if (isControl(it)) ' '.code else it) } }
            var name = spaced.trim()
            // Whole characters as people see them, not the code points they are made of.
            val characters = BreakIterator.getCharacterInstance().apply { setText(name) }
            while (name.length() > LONGEST_NAME) name = name.substring(0, characters.preceding(name.length))
            return name.trim().ifEmpty { null }
        }

        private fun String.length() = codePointCount(0, length)
        private fun isControl(codePoint: Int) = Character.getType(codePoint) == Character.CONTROL.toInt()
    }
}

/** The two QR codes of protocol/README.md, section 3. */
sealed interface PairingCode {
    val server: ServerAddress

    data class First(override val server: ServerAddress, val invite: Secret) : PairingCode
    data class Someone(override val server: ServerAddress, val invite: Secret?, val card: PersonCard) : PairingCode

    val text: String
        get() {
            val (kind, fields) = when (this) {
                is First -> "first" to listOf("s" to server.text, "i" to invite.hex)
                is Someone -> "person" to listOfNotNull(
                    "s" to server.text, invite?.let { "i" to it.hex }, "d" to card.contact.id.hex,
                    "k" to BASE64.encodeToString(card.contact.publicKey), "p" to card.platform.code, "n" to card.name,
                )
            }
            return "$SCHEME$kind?" + (listOf("v" to "1") + fields).joinToString("&") { (key, value) -> "$key=${percentEncode(value)}" }
        }

    companion object {
        private const val SCHEME = "porchlight:"
        private val BASE64 = Base64.getUrlEncoder().withoutPadding()

        /** @throws PairingCodeException when the text is not a code that this version can use. */
        fun parse(text: String): PairingCode {
            if (!text.startsWith(SCHEME)) throw PairingCodeException(PairingError.NOT_OURS)
            val (kind, query) = text.removePrefix(SCHEME).split("?", limit = 2).also { if (it.size < 2) damaged() }
            val fields = fields(query) ?: damaged()
            val version = fields["v"]?.toLongOrNull() ?: damaged()
            if (version > 1) throw PairingCodeException(PairingError.NEWER_VERSION)
            val server = fields["s"]?.let(ServerAddress::parse)
            if (version != 1L || server == null) damaged()
            // Missing is fine for a person, unreadable never is.
            val invite = fields["i"]?.let { Secret.fromHex(it) ?: damaged() }
            return when (kind) {
                "first" -> First(server, invite ?: damaged())
                "person" -> Someone(server, invite, card(fields) ?: damaged())
                else -> damaged()
            }
        }

        private fun damaged(): Nothing = throw PairingCodeException(PairingError.DAMAGED)

        private fun card(fields: Map<String, String>): PersonCard? {
            val id = fields["d"]?.let(DeviceId::fromHex) ?: return null
            val key = fields["k"]?.let(::key) ?: return null
            val platform = Platform.entries.firstOrNull { it.code == fields["p"] } ?: return null
            return PersonCard.of(Contact(id, key), fields["n"] ?: return null, platform)
        }

        /** Only in the form that [text] writes. */
        private fun key(text: String): ByteArray? = try {
            Base64.getUrlDecoder().decode(text).takeIf { it.size == 32 && BASE64.encodeToString(it) == text }
        } catch (_: IllegalArgumentException) {
            null
        }

        private fun fields(query: String): Map<String, String>? {
            val fields = mutableMapOf<String, String>()
            for (pair in query.split("&")) {
                val parts = pair.split("=", limit = 2)
                if (parts.size < 2) return null
                if (fields.put(parts[0], percentDecode(parts[1]) ?: return null) != null) return null
            }
            return fields
        }
    }
}

private const val PLAIN = "-._~"

private fun percentEncode(text: String) = buildString {
    for (byte in text.toByteArray()) {
        val c = byte.toInt().toChar()
        if (c in 'a'..'z' || c in 'A'..'Z' || c in '0'..'9' || c in PLAIN) append(c) else append("%%%02X".format(byte))
    }
}

/** Null when a percent sign is not followed by two digits, or the bytes are not text. */
private fun percentDecode(text: String): String? {
    val bytes = text.toByteArray()
    val decoded = ByteBuffer.allocate(bytes.size)
    var i = 0
    while (i < bytes.size) {
        if (bytes[i] == '%'.code.toByte()) {
            if (i + 2 >= bytes.size) return null
            val (high, low) = listOf(bytes[i + 1], bytes[i + 2]).map { Character.digit(it.toInt(), 16) }
            if (high < 0 || low < 0) return null
            decoded.put((high * 16 + low).toByte())
            i += 3
        } else {
            decoded.put(bytes[i])
            i += 1
        }
    }
    return try {
        Charsets.UTF_8.newDecoder().decode(decoded.flip()).toString()
    } catch (_: CharacterCodingException) {
        null
    }
}
