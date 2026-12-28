package bringback.link

import java.io.BufferedInputStream
import java.io.IOException
import java.io.InputStream
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.LinkedBlockingDeque
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.SynchronousQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit
import javax.net.ssl.SSLSocket

/** One request of the Mac. [body] ends where the request ends. */
internal class PhoneRequest(
    val method: String,
    val path: String,
    val headers: Map<String, String>,
    val body: InputStream,
    /** Ends this connection, so that nobody waits for it any more. */
    val hangUp: () -> Unit = {}
)

/** [after] runs once the Mac has the answer. */
internal class PhoneReply(val status: Int, val json: String, val after: () -> Unit = {})

/**
 * Takes requests from the paired Mac, and from nobody else. See decision 048.
 *
 * It knows just enough HTTP for that one client: one request for each connection, with its length
 * given. Nothing at all is read from a device before TLS has checked its key.
 *
 * [macSeenAt] gets the address of each checked connection, in case the Mac has a new one.
 */
public class PhoneServer internal constructor(
    private val identity: PhoneIdentity,
    private val mac: Fingerprint,
    private val patience: Patience,
    private val macSeenAt: (InetAddress) -> Unit,
    private val answer: (PhoneRequest) -> PhoneReply,
    private val log: (String, Throwable) -> Unit = { _, _ -> }
) : AutoCloseable {
    /** How long the other side may stay silent, in milliseconds. */
    internal class Patience(val connect: Int = 10_000, val body: Int = 30_000)

    public constructor(
        identity: PhoneIdentity,
        mac: Fingerprint,
        receiver: FileReceiver,
        events: Events
    ) : this(
        identity,
        mac,
        Patience(),
        events::macSeenAt,
        {
            it.unpairedAnswer(events::unpaired) ?: it.textAnswer(events::text) ?: it.alertAnswer(events::alert)
                ?: receiver.answer(it)
        },
        events::problem
    )

    /** What else can happen. All of it comes on threads of this server. */
    public interface Events {
        /** Called for each connection of the Mac, in case it has a new address. */
        public fun macSeenAt(address: InetAddress) {}

        /** The person has unpaired on the Mac. */
        public fun unpaired() {}

        /** For the log. Never with a name or content. */
        public fun problem(what: String, error: Throwable) {}

        /** The Mac wants this in the phone's clipboard. */
        public fun text(text: SentText) {}

        /** Somebody is at the Mac. Returns whether it was saved. If not, the Mac sends it again later. */
        public fun alert(alert: GuardAlert): Boolean = false
    }

    private val listener = ServerSocket()
    private val open = ConcurrentHashMap.newKeySet<Socket>()

    /** Those who have not shown the Mac's key yet, in the order in which they came. */
    private val strangers = LinkedBlockingDeque<Socket>()

    // Whoever is on the Wi-Fi can knock. So the number of visitors at a time is limited.
    private val workers: ExecutorService =
        ThreadPoolExecutor(0, MOST_VISITORS, 10, TimeUnit.SECONDS, SynchronousQueue())
    private val door = Executors.newSingleThreadExecutor()

    /** Starts listening and returns the port. */
    @Throws(IOException::class)
    public fun start(host: String = "0.0.0.0"): Int {
        listener.bind(InetSocketAddress(host, 0), MOST_VISITORS)
        door.execute(::welcome)
        return listener.localPort
    }

    private fun welcome() {
        while (!listener.isClosed) {
            val visitor = try {
                listener.accept()
            } catch (_: IOException) {
                continue
            }
            open += visitor
            strangers += visitor
            if (!isTaken(visitor)) visitor.leaveAfter { }
        }
    }

    /**
     * If everybody is busy, whoever has waited longest without a key has to go. Otherwise a few silent strangers on
     * the Wi-Fi could keep the Mac out for good.
     */
    private fun isTaken(visitor: Socket): Boolean {
        repeat(TRIES) {
            try {
                workers.execute { visitor.leaveAfter(::serve) }
                return true
            } catch (_: RejectedExecutionException) {
                val oldest = strangers.peek()?.takeIf { it != visitor }
                if (oldest != null) {
                    strangers -= oldest
                    quietly(oldest::close)
                }
                // Its worker needs a moment to notice.
                if (!pause()) return false
            }
        }
        return false
    }

    /** False if this server is closing. */
    private fun pause(): Boolean = try {
        Thread.sleep(PAUSE)
        true
    } catch (_: InterruptedException) {
        false
    }

    private fun quietly(action: () -> Unit) = try {
        action()
    } catch (_: IOException) {
        // It was closing already.
    }

    private fun Socket.leaveAfter(visit: (Socket) -> Unit) = try {
        use(visit)
    } catch (_: IOException) {
        // A stranger, or a connection that broke. Whoever sends starts again.
    } catch (error: RuntimeException) {
        // Such as a key store that did not answer. One visit may fail, but on Android, this would end the whole app.
        log("A visit went wrong", error)
    } finally {
        open -= this
        strangers -= this
    }

    private fun serve(plain: Socket) {
        plain.soTimeout = patience.connect
        plain.tcpNoDelay = true
        // A fresh context each time, because TLS could otherwise resume without checking the key again.
        val secure = LinkTls.server(identity, mac).createSocket(plain, null, plain.port, true) as SSLSocket
        secure.use {
            LinkTls.demandMac(it)
            it.startHandshake()
            // Checked once more, so that nothing depends on how a TLS library calls us.
            val key = it.session.peerCertificates.firstOrNull()?.let(Fingerprint::of)
            if (it.session.protocol != "TLSv1.3" || key != mac) return
            strangers -= plain
            macSeenAt(plain.inetAddress)
            val input = BufferedInputStream(it.inputStream, 65_536)
            val request = readRequest(input, plain::close) ?: return it.reply(PhoneReply(400, "{}"))
            plain.soTimeout = patience.body
            val reply = answer(request)
            try {
                it.reply(reply)
            } finally {
                reply.after()
            }
        }
    }

    private fun SSLSocket.reply(reply: PhoneReply) {
        val body = reply.json.encodeToByteArray()
        val head = "HTTP/1.1 ${reply.status} \r\ncontent-type: application/json\r\n" +
            "content-length: ${body.size}\r\nconnection: close\r\n\r\n"
        outputStream.write(head.encodeToByteArray() + body)
        outputStream.flush()
        // We may answer before the whole file came. Closing at once could make the Mac lose the
        // answer, so give it a moment to read it and hang up first.
        soTimeout = 2_000
        try {
            shutdownOutput()
            val rest = ByteArray(65_536)
            val end = System.nanoTime() + 2_000_000_000
            while (System.nanoTime() < end) if (inputStream.read(rest) < 0) break
        } catch (_: IOException) {
            // It hung up already.
        }
    }

    /** Null if this is not a request that our Mac would send. */
    private fun readRequest(input: InputStream, hangUp: () -> Unit): PhoneRequest? {
        var left = LONGEST_HEAD
        fun line(): String? {
            val text = StringBuilder()
            while (left-- > 0) {
                val next = input.read()
                if (next < 0) throw IOException("The request ended early")
                if (next == '\n'.code) return text.removeSuffix("\r").toString()
                text.append(next.toChar())
            }
            return null
        }

        val first = line()?.split(' ') ?: return null
        if (first.size != 3 || first[2] != "HTTP/1.1") return null
        val headers = mutableMapOf<String, String>()
        while (true) {
            val line = line() ?: return null
            if (line.isEmpty()) break
            val name = line.substringBefore(':', "").lowercase()
            // The same header twice could mean two different things to two readers.
            if (name.isEmpty() || headers.put(name, line.substringAfter(':').trim()) != null) return null
        }
        if ("transfer-encoding" in headers) return null
        val length = when (val given = headers["content-length"]) {
            null -> 0L
            else -> given.takeIf { text -> text.all { it in '0'..'9' } }?.toLongOrNull() ?: return null
        }
        return PhoneRequest(first[0], first[1], headers, OnlySoMuch(input, length), hangUp)
    }

    /** Hangs up on everyone, at once. */
    override fun close() {
        listener.close()
        door.shutdownNow()
        workers.shutdownNow()
        for (visitor in open) {
            try {
                visitor.close()
            } catch (_: IOException) {
                // It was closing already.
            }
        }
    }

    private companion object {
        const val MOST_VISITORS = 8
        const val TRIES = 20
        const val PAUSE = 10L
        const val LONGEST_HEAD = 16_384
    }
}

/** Null if this request is about something else. */
internal fun PhoneRequest.unpairedAnswer(unpaired: () -> Unit): PhoneReply? {
    if (method != "POST" || path != "/v1/unpair") return null
    val text = body.readNBytesOf(LONGEST_GOODBYE).decodeToString()
    return if (LiveMessage.isUnpaired(text)) PhoneReply(200, """{"v":1}""", unpaired) else PhoneReply(400, "{}")
}

private fun PhoneRequest.textAnswer(take: (SentText) -> Unit): PhoneReply? {
    if (method != "POST" || path != "/v1/text") return null
    val message = body.readNBytesOf(SentText.LONGEST_MESSAGE + 1)
    val text = if (message.size > SentText.LONGEST_MESSAGE) null else SentText.read(message.decodeToString())
    if (text == null) return PhoneReply(400, "{}")
    take(text)
    return PhoneReply(200, TextSender.TAKEN)
}

private fun PhoneRequest.alertAnswer(take: (GuardAlert) -> Boolean): PhoneReply? {
    if (method != "POST" || path != "/v1/guard") return null
    val message = body.readNBytesOf(GuardAlert.LONGEST_MESSAGE + 1)
    val alert = if (message.size > GuardAlert.LONGEST_MESSAGE) null else GuardAlert.read(message.decodeToString())
    return when {
        alert == null -> PhoneReply(400, "{}")
        take(alert) -> PhoneReply(200, """{"v":1}""")
        else -> PhoneReply(503, "{}")
    }
}

private const val LONGEST_GOODBYE = 1_024

/** Ends after [left] bytes. If the connection ends earlier, reading fails, so nothing is cut off unseen. */
private class OnlySoMuch(private val input: InputStream, private var left: Long) : InputStream() {
    override fun read(): Int {
        val one = ByteArray(1)
        return if (read(one, 0, 1) < 0) -1 else one[0].toInt() and 0xff
    }

    override fun read(into: ByteArray, offset: Int, length: Int): Int {
        if (length == 0) return 0
        if (left == 0L) return -1
        val count = input.read(into, offset, minOf(length.toLong(), left).toInt())
        if (count < 0) throw IOException("The connection ended early")
        left -= count
        return count
    }
}
