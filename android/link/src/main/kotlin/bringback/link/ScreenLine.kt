package bringback.link

import java.io.IOException
import java.nio.ByteBuffer
import java.util.concurrent.TimeUnit
import okhttp3.Call
import okhttp3.HttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody
import okio.BufferedSink

/**
 * Sends this phone's screen to the paired Mac for as long as the person shares it. See "The phone's
 * screen" in `protocol/README.md`.
 */
public class ScreenLine(identity: PhoneIdentity, mac: Fingerprint) {
    public enum class Kind { ALIVE, SETUP, KEY, PICTURE, SOUND }

    /** Takes the parts one by one. It waits while the network is slow, so nothing piles up. */
    public fun interface Parts {
        @Throws(IOException::class)
        public fun send(kind: Kind, content: ByteBuffer)
    }

    private val client = LinkTls.client(identity, mac).newBuilder()
        .connectTimeout(5, TimeUnit.SECONDS)
        .writeTimeout(10, TimeUnit.SECONDS)
        .retryOnConnectionFailure(false)
        .build()

    @Volatile
    private var call: Call? = null

    /**
     * Connects, and lets [share] send until it returns. It blocks until then. Returns false if the
     * Mac has not asked for it, or if the connection broke.
     */
    public fun hold(address: MacAddress, share: (Parts) -> Unit): Boolean {
        val url = HttpUrl.Builder().scheme("https").host(address.host).port(address.port).addPathSegments("v1/screen")
        val body = object : RequestBody() {
            override fun contentType() = "application/octet-stream".toMediaType()

            override fun isOneShot() = true

            override fun writeTo(sink: BufferedSink) = share { kind, content ->
                sink.writeByte(kind.ordinal).writeInt(content.remaining())
                sink.write(content)
                sink.flush()
            }
        }
        return try {
            val call = client.newCall(Request.Builder().url(url.build()).post(body).build())
            this.call = call
            call.execute().use { it.isSuccessful }
        } catch (_: IOException) {
            false
        }
    }

    /** Hangs up at once, whatever is on its way. */
    public fun hangUp() {
        call?.cancel()
    }
}
