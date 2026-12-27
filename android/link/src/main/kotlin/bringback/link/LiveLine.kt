package bringback.link

import java.net.ConnectException
import java.net.SocketTimeoutException
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resume
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CancellableContinuation
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.HttpUrl
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener

/** The line that this phone keeps open to the paired Mac. See decision 048. */
public class LiveLine(identity: PhoneIdentity, mac: Fingerprint) {
    private val client = LinkTls.client(identity, mac).newBuilder()
        .connectTimeout(5, TimeUnit.SECONDS)
        // Without an answer to a ping, the line is broken. The Mac expects one at least every minute.
        .pingInterval(20, TimeUnit.SECONDS)
        .build()

    @Volatile
    private var socket: WebSocket? = null

    /** Completed when the line ends. True means that the Mac hung up in good order. */
    @Volatile
    private var ended = CompletableDeferred<Boolean>()

    /** Why the line has ended, or never opened. */
    public enum class End {
        /** It was open, and then it broke or the Mac hung up. */
        LOST,

        /** The Mac is there, but nobody answers. Usually its firewall blocks the app. */
        BLOCKED,

        /** The Mac does not know this phone any more. */
        REFUSED,

        /** The Mac has an older version of the app, which knows nothing of an open line. */
        OLD_MAC
    }

    /**
     * Connects, tells the Mac at which [port] we take files, and returns when the line has ended.
     * [opened] is called once the Mac has let us in, and [news] with what it says from then on. Cancelling hangs up.
     */
    public suspend fun hold(address: MacAddress, port: Int, news: (LiveNews) -> Unit = {}, opened: () -> Unit): End {
        val url = HttpUrl.Builder().scheme("https").host(address.host).port(address.port).addPathSegments("v1/live")
        return try {
            suspendCancellableCoroutine { waiting ->
                val listener = Listener(port, news, opened, waiting)
                val opening = client.newWebSocket(Request.Builder().url(url.build()).build(), listener)
                waiting.invokeOnCancellation { opening.cancel() }
            }
        } finally {
            socket = null
        }
    }

    /** Ends the line, to open it again in a better place. */
    public fun hangUp() {
        socket?.cancel()
    }

    /** Returns false if there is no line. Nothing is kept for later, because it would be old by then. */
    public fun say(message: LiveMessage): Boolean {
        val line = socket ?: return false
        // On a slow network, skip some movements and do not let them pile up.
        if (message.canBeSkipped && line.queueSize() > MOST_WAITING) return true
        return line.send(message.encode())
    }

    /**
     * Tells the Mac that the person has unpaired, and waits a moment until it has heard it. The Mac
     * then hangs up. Returns false if it could not be reached, so the person has to unpair there too.
     */
    public suspend fun sayUnpaired(): Boolean {
        val end = ended
        if (!say(LiveMessage.Unpaired)) return false
        return withTimeoutOrNull(2.seconds) { end.await() } ?: false
    }

    /** The next one says where it is now, so nobody misses it. A relative movement would be missed. */
    private val LiveMessage.canBeSkipped: Boolean
        get() = this is LiveMessage.DragMove || (this is LiveMessage.Input && what is ControlInput.Place)

    private inner class Listener(
        private val port: Int,
        private val news: (LiveNews) -> Unit,
        private val opened: () -> Unit,
        private val waiting: CancellableContinuation<End>
    ) : WebSocketListener() {
        private var wasOpen = false

        override fun onOpen(webSocket: WebSocket, response: Response) {
            wasOpen = true
            ended = CompletableDeferred()
            webSocket.send(LiveMessage.Ready(port).encode())
            socket = webSocket
            opened()
        }

        override fun onMessage(webSocket: WebSocket, text: String) {
            LiveNews.read(text)?.let(news)
        }

        override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
            webSocket.close(NORMAL, null)
            ended.complete(code == NORMAL)
            end(End.LOST)
        }

        override fun onClosed(webSocket: WebSocket, code: Int, reason: String): Unit = end(End.LOST)

        override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?): Unit = end(
            when {
                wasOpen -> End.LOST
                response != null -> End.OLD_MAC
                // Nobody took the call, so the two never got as far as checking keys.
                t is ConnectException || t is SocketTimeoutException -> End.BLOCKED
                else -> End.REFUSED
            }
        )

        private fun end(why: End) {
            ended.complete(false)
            if (waiting.isActive) waiting.resume(why)
        }
    }

    private companion object {
        const val NORMAL = 1000
        const val MOST_WAITING = 4_096L
    }
}
