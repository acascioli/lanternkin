@file:OptIn(ExperimentalUnsignedTypes::class)

package message

import com.ionspin.kotlin.crypto.GeneralLibsodiumException
import com.ionspin.kotlin.crypto.LibsodiumInitializer
import com.ionspin.kotlin.crypto.box.Box
import com.ionspin.kotlin.crypto.box.BoxCorruptedOrTamperedDataException
import com.ionspin.kotlin.crypto.util.LibsodiumRandom
import java.util.concurrent.CountDownLatch

/** The only place that talks to libsodium. The library must be loaded before its first use. */
internal object Sodium {
    const val NONCE_SIZE = 24

    class KeyPair(val publicKey: ByteArray, val secretKey: ByteArray)

    init {
        val ready = CountDownLatch(1)
        LibsodiumInitializer.initializeWithCallback { ready.countDown() }
        ready.await()
    }

    fun random(size: Int): ByteArray = LibsodiumRandom.buf(size).toByteArray()

    fun newKeyPair(): KeyPair = Box.keypair().let { KeyPair(it.publicKey.toByteArray(), it.secretKey.toByteArray()) }

    /** Returns null when the public key cannot be used, for example because it is all zeros. */
    fun seal(plain: ByteArray, publicKey: ByteArray, secretKey: ByteArray): ByteArray? {
        val nonce = random(NONCE_SIZE)
        return try {
            nonce + Box.easy(
                plain.toUByteArray(), nonce.toUByteArray(), publicKey.toUByteArray(), secretKey.toUByteArray(),
            ).toByteArray()
        } catch (_: GeneralLibsodiumException) {
            null
        }
    }

    /** Returns null when the box is not authentic. */
    fun open(box: ByteArray, publicKey: ByteArray, secretKey: ByteArray): ByteArray? = try {
        Box.openEasy(
            box.copyOfRange(NONCE_SIZE, box.size).toUByteArray(), box.copyOf(NONCE_SIZE).toUByteArray(),
            publicKey.toUByteArray(), secretKey.toUByteArray(),
        ).toByteArray()
    } catch (_: BoxCorruptedOrTamperedDataException) {
        null
    }
}
