package kit

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeoutOrNull
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URI
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlin.time.Duration.Companion.seconds

class Request(val method: String, val url: String, val token: String?, val body: ByteArray? = null)

class Answer(val status: Int, val body: ByteArray)

fun interface Transport {
    /** @throws IOException when no answer came. */
    suspend fun send(request: Request): Answer
}

/** Nothing is written to the disk, and a redirect never carries the token elsewhere. */
object Network : Transport {
    private val patience = 15.seconds
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    override suspend fun send(request: Request): Answer = withTimeoutOrNull(patience) {
        val connection = URI(request.url).toURL().openConnection() as HttpURLConnection
        // The thread that waits for the network cannot be interrupted, only disconnected.
        suspendCancellableCoroutine { waiting ->
            waiting.invokeOnCancellation { scope.launch { connection.disconnect() } }
            scope.launch {
                val answer = runCatching { travel(connection, request) }
                answer.onSuccess(waiting::resume).onFailure(waiting::resumeWithException)
            }
        }
    } ?: throw IOException("No answer in time")

    private fun travel(connection: HttpURLConnection, request: Request): Answer = try {
        connection.requestMethod = request.method
        connection.instanceFollowRedirects = false
        connection.useCaches = false
        connection.connectTimeout = patience.inWholeMilliseconds.toInt()
        connection.readTimeout = patience.inWholeMilliseconds.toInt()
        request.token?.let { connection.setRequestProperty("Authorization", "Bearer $it") }
        request.body?.let { body ->
            connection.doOutput = true
            connection.setRequestProperty("Content-Type", "application/json")
            connection.outputStream.use { it.write(body) }
        }
        val status = connection.responseCode
        val stream = if (status < 400) connection.inputStream else connection.errorStream
        Answer(status, stream?.use { it.readBytes() } ?: ByteArray(0))
    } catch (e: RuntimeException) {
        // Disconnected while it was working.
        throw IOException(e)
    } finally {
        connection.disconnect()
    }
}
