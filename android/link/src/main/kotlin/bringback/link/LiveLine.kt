package bringback.link

import java.util.concurrent.TimeUnit
import kotlin.coroutines.resume
import kotlinx.coroutines.CancellableContinuation
import kotlinx.coroutines.suspendCancellableCoroutine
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

    /**
     * Connects, tells the Mac at which [port] we take files, and returns when the line has ended.
     * [opened] is called once the Mac has let us in. Cancelling hangs up.
     */
    public suspend fun hold(address: MacAddress, port: Int, opened: () -> Unit) {
        val url = HttpUrl.Builder().scheme("https").host(address.host).port(address.port).addPathSegments("v1/live")
        try {
            suspendCancellableCoroutine { waiting ->
                val listener = Listener(port, opened, waiting)
                val opening = client.newWebSocket(Request.Builder().url(url.build()).build(), listener)
                waiting.invokeOnCancellation { opening.cancel() }
            }
        } finally {
            socket = null
        }
    }

    /** Returns false if there is no line. Nothing is kept for later, because it would be old by then. */
    public fun say(message: LiveMessage): Boolean {
        val line = socket ?: return false
        // On a slow network, skip some movements and do not let them pile up.
        if (message is LiveMessage.DragMove && line.queueSize() > MOST_WAITING) return true
        return line.send(message.encode())
    }

    private inner class Listener(
        private val port: Int,
        private val opened: () -> Unit,
        private val waiting: CancellableContinuation<Unit>
    ) : WebSocketListener() {
        override fun onOpen(webSocket: WebSocket, response: Response) {
            webSocket.send(LiveMessage.Ready(port).encode())
            socket = webSocket
            opened()
        }

        override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
            webSocket.close(NORMAL, null)
            end()
        }

        override fun onClosed(webSocket: WebSocket, code: Int, reason: String): Unit = end()

        override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?): Unit = end()

        private fun end() {
            if (waiting.isActive) waiting.resume(Unit)
        }
    }

    private companion object {
        const val NORMAL = 1000
        const val MOST_WAITING = 4_096L
    }
}
