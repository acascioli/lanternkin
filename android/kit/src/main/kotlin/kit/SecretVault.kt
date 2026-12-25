package kit

import engine.replaceWith
import java.io.File
import java.io.IOException

/** The vault does not answer now. Another time it may. */
class VaultException(message: String, cause: Exception? = null) : IOException(message, cause)

/** Keeps one small secret, which never leaves this phone. */
interface SecretVault {
    /** @throws VaultException when nobody can say what is inside. */
    fun read(): ByteArray?

    /** @throws IOException when it was not stored. */
    fun write(data: ByteArray)

    /** @throws IOException when it is still there. */
    fun delete()
}

/** A file that can be read only with a key kept in the chip of the phone. */
class FileVault(private val file: File, private val key: Key) : SecretVault {
    interface Key {
        /** @throws VaultException when the chip does not answer. */
        fun seal(plain: ByteArray): ByteArray

        /**
         * Null when this phone will never be able to open it.
         *
         * @throws VaultException when the chip does not answer.
         */
        fun open(sealed: ByteArray): ByteArray?
    }

    /** What the file holds, so that the chip is asked only once. */
    private var known: ByteArray? = null

    @Synchronized
    override fun read(): ByteArray? {
        known?.let { return it.copyOf() }
        if (!file.exists()) return null
        val sealed = try {
            file.readBytes()
        } catch (e: IOException) {
            throw VaultException("unreadable", e)
        }
        // Something was here and is lost: not the same as nothing.
        return key.open(sealed)?.also { known = it.copyOf() } ?: ByteArray(0)
    }

    @Synchronized
    override fun write(data: ByteArray) {
        file.replaceWith(key.seal(data))
        known = data.copyOf()
    }

    @Synchronized
    override fun delete() {
        if (file.exists() && !file.delete()) throw VaultException("not deleted")
        known = null
    }
}
