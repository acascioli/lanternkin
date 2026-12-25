package engine

import java.io.File
import java.io.FileOutputStream
import java.nio.file.Files
import java.nio.file.StandardCopyOption.ATOMIC_MOVE
import java.nio.file.StandardCopyOption.REPLACE_EXISTING

/**
 * Writes the whole content or nothing: after a crash the file has either the old one or the new one.
 *
 * @throws java.io.IOException when it cannot be written.
 */
fun File.replaceWith(content: ByteArray) {
    val fresh = File("$path.new")
    FileOutputStream(fresh).use {
        it.write(content)
        it.fd.sync()
    }
    Files.move(fresh.toPath(), toPath(), ATOMIC_MOVE, REPLACE_EXISTING)
}
