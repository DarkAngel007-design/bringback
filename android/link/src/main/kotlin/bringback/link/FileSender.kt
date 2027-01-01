package bringback.link

import java.io.IOException
import java.io.InputStream
import java.security.MessageDigest
import java.util.concurrent.TimeUnit
import kotlin.time.Duration
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl
import okhttp3.MediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.toRequestBody
import okio.BufferedSink

/** Something to send. [open] is called once to read it all, and again for each try. */
public interface FileSource {
    public val name: String
    public val shareAction: String? get() = null
    public val mimeType: String?

    @Throws(IOException::class)
    public fun open(): InputStream
}

/** Where the Mac listens at the moment. */
public data class MacAddress(val host: String, val port: Int)

/** Why a file did not arrive. */
public sealed class TransferException(message: String) : Exception(message) {
    /** The file is gone, or the other app does not let us read it. */
    public class Unreadable : TransferException("The file cannot be read")

    /** It was edited while it was being sent. */
    public class Changed : TransferException("The file changed while it was sent")

    /** The Mac said no, in words for the person. */
    public class Refused(override val message: String, public val nextStep: String) : TransferException(message)

    /** The Mac stayed out of reach. Sending the same [PreparedFile] again continues where it stopped. */
    public class Unreachable : TransferException("The Mac stayed out of reach")
}

/**
 * A file that has been read once and is ready to send.
 *
 * Keep it between tries. It carries the ID that lets the Mac continue a file it already has part of.
 */
public class PreparedFile internal constructor(internal val source: FileSource, offer: FileOffer) {
    internal var offer: FileOffer = offer
        private set
    public val size: Long get() = offer.size

    /** The Mac has an older version of the app. It takes the file, but cannot open or transcribe it. */
    public var isOnlySaved: Boolean = false
        private set

    internal fun onlySave() {
        offer = offer.copy(shareAction = null)
        isOnlySaved = true
    }
}

/** Sends files to the paired Mac, of any type and any size. See decision 033. */
public class FileSender internal constructor(
    identity: PhoneIdentity,
    mac: Fingerprint,
    /** Waits between tries. It gives up after the last one, unless bytes got through in between. */
    private val pauses: List<Duration>
) {
    public constructor(identity: PhoneIdentity, mac: Fingerprint) :
        this(identity, mac, listOf(250.milliseconds, 1.seconds, 2.seconds, 4.seconds, 8.seconds))

    private val base = LinkTls.client(identity, mac).newBuilder()
        .connectTimeout(5, TimeUnit.SECONDS)
        .writeTimeout(60, TimeUnit.SECONDS)
        // A lost connection starts again with an offer, and never with half a request.
        .retryOnConnectionFailure(false)
        .build()

    // Patient, because after a restart the Mac first reads back what it already has.
    private val asking = base.newBuilder().readTimeout(10, TimeUnit.MINUTES).build()
    private val uploading = base.newBuilder().readTimeout(60, TimeUnit.SECONDS).build()

    /**
     * Returns when the Mac has checked and saved the file. [locate] is asked before each try, because
     * addresses on Wi-Fi change. It looks for some seconds and gives null if the Mac is not there. [progress] gets the number of bytes that are on their way.
     */
    public suspend fun send(file: PreparedFile, locate: suspend () -> MacAddress?, progress: (Long) -> Unit = {}) {
        var failures = 0
        var damaged = 0
        var furthest = -1L
        var searches = 0
        while (true) {
            var reached = -1L
            try {
                val address = locate()
                if (address == null) {
                    // Looking already takes a while. After a second time, the person should know.
                    searches++
                    if (searches == MOST_SEARCHES) throw TransferException.Unreachable()
                    continue
                }
                searches = 0
                val reply = deliver(file, address, progress) { reached = it }
                when (reply) {
                    FileReply.Done -> return
                    is FileReply.Refused -> {
                        if (file.offer.shareAction == null) {
                            throw TransferException.Refused(reply.message, reply.nextStep)
                        }
                        // An older Mac refuses an offer with a wish. Without it, it takes the file.
                        file.onlySave()
                        continue
                    }
                    is FileReply.Send -> if (reply.offset == 0L) {
                        // Everything arrived, but the hash is wrong. The usual cause is an edit while sending.
                        damaged++
                        if (damaged == 2) throw TransferException.Changed()
                        continue
                    }
                }
            } catch (_: IOException) {
                if (reached > furthest) failures = 0
                furthest = maxOf(furthest, reached)
            }
            if (failures == pauses.size) throw TransferException.Unreachable()
            delay(pauses[failures])
            failures++
        }
    }

    /**
     * Tells the Mac to throw away what it has of a file that was cancelled, and returns whether it did. If it is out
     * of reach or older than this, it does so by itself after some days.
     */
    public suspend fun forget(file: PreparedFile, address: MacAddress): Boolean {
        val url = HttpUrl.Builder().scheme("https").host(address.host).port(address.port)
            .addPathSegments("v1/files").addPathSegment(file.offer.id).build()
        return try {
            uploading.ask(Request.Builder().url(url).delete().build()) == TextSender.TAKEN
        } catch (_: IOException) {
            false
        }
    }

    /** One try: offer the file, then send whatever the Mac is missing. */
    private suspend fun deliver(
        file: PreparedFile,
        address: MacAddress,
        progress: (Long) -> Unit,
        reached: (Long) -> Unit
    ): FileReply {
        val offer = file.offer
        val files = HttpUrl.Builder().scheme("https").host(address.host).port(address.port).addPathSegments("v1/files")
        val question = Request.Builder().url(files.build()).post(offer.message().toRequestBody(jsonType)).build()
        val answer = read(asking, question)
        if (answer !is FileReply.Send) return answer
        if (answer.offset > offer.size) throw IOException("The Mac asks for more than there is")
        reached(answer.offset)
        val body = Rest(file, answer.offset, progress)
        val upload = Request.Builder()
            .url(files.addPathSegment(offer.id).build())
            .header("Upload-Offset", answer.offset.toString())
            .put(body)
            .build()
        return try {
            read(uploading, upload)
        } catch (error: IOException) {
            // Our own trouble with the file, which no new connection would solve.
            throw body.problem ?: error
        }
    }

    private suspend fun read(client: OkHttpClient, request: Request): FileReply =
        FileReply.read(client.ask(request)) ?: throw IOException("The answer makes no sense")

    /** The part of the file that the Mac does not have yet, read while it is sent. */
    private class Rest(private val file: PreparedFile, private val offset: Long, private val progress: (Long) -> Unit) :
        RequestBody() {
        var problem: TransferException? = null

        override fun contentType(): MediaType? = null

        override fun contentLength(): Long = file.size - offset

        override fun isOneShot(): Boolean = true

        override fun writeTo(sink: BufferedSink) {
            val stream = try {
                file.source.open()
            } catch (error: Exception) {
                problem = TransferException.Unreadable()
                throw IOException(error)
            }
            stream.use {
                if (!it.skipTo(offset)) changed()
                var position = offset
                val piece = ByteArray(PIECE)
                progress(position)
                while (position < file.size) {
                    val count = it.read(piece, 0, minOf(PIECE.toLong(), file.size - position).toInt())
                    // Shorter than when we read it first, so it was changed.
                    if (count < 0) changed()
                    sink.write(piece, 0, count)
                    position += count
                    progress(position)
                }
            }
        }

        private fun changed(): Nothing {
            problem = TransferException.Changed()
            throw IOException("The file is shorter now")
        }

        private fun InputStream.skipTo(offset: Long): Boolean {
            var left = offset
            while (left > 0) {
                val skipped = skip(left)
                if (skipped > 0) {
                    left -= skipped
                } else if (read() < 0) {
                    return false
                } else {
                    left--
                }
            }
            return true
        }
    }

    public companion object {
        private const val PIECE = 262_144
        private const val MOST_SEARCHES = 2

        /** Reads the whole file, to work out the hash that lets the Mac check it. */
        public suspend fun prepare(source: FileSource): PreparedFile = withContext(Dispatchers.IO) {
            val hash = MessageDigest.getInstance("SHA-256")
            var size = 0L
            try {
                source.open().use { stream ->
                    val piece = ByteArray(PIECE)
                    while (true) {
                        ensureActive()
                        val count = stream.read(piece)
                        if (count < 0) break
                        hash.update(piece, 0, count)
                        size += count
                    }
                }
            } catch (error: CancellationException) {
                throw error
            } catch (_: Exception) {
                // Another app gives us the file, and whatever goes wrong there comes out here.
                throw TransferException.Unreadable()
            }
            val offer = FileOffer(
                id = FileOffer.newId(),
                name = FileOffer.safeName(source.name),
                size = size,
                sha256 = hash.digest().toHexString(),
                mimeType = FileOffer.safeType(source.mimeType),
                shareAction = source.shareAction
            )
            PreparedFile(source, offer)
        }
    }
}
