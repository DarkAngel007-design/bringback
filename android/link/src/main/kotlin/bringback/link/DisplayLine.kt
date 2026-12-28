package bringback.link

import bringback.link.ScreenLine.Kind
import java.io.IOException
import java.util.UUID
import java.util.concurrent.TimeUnit
import kotlinx.serialization.Serializable
import okhttp3.Call
import okhttp3.HttpUrl
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okio.BufferedSource

/** Gets a picture of the Mac to show on this phone. See "The phone as a display" in `protocol/README.md`. */
public class DisplayLine(identity: PhoneIdentity, mac: Fingerprint) {
    /**
     * The size of this screen in pixels. With [isLow], the Mac makes a smaller picture for a slow way.
     * [number] is the Mac's display to show, beginning with the main one.
     */
    public data class Screen(val width: Int, val height: Int, val isLow: Boolean, val number: Int = 0)

    public enum class End {
        /** The Mac did not want it, or not any more. */
        OVER,

        /** The Mac may not show its screen, because macOS does not allow it yet. */
        NOT_ALLOWED,

        /** The connection broke, or there never was one. */
        LOST
    }

    private val client = LinkTls.client(identity, mac).newBuilder()
        .connectTimeout(5, TimeUnit.SECONDS)
        // The Mac needs a few seconds to add a display. After that it sends something twice a second.
        .readTimeout(12, TimeUnit.SECONDS)
        .retryOnConnectionFailure(false)
        .build()

    @Volatile
    private var call: Call? = null

    /**
     * Connects, and hands every part to [take] until it is over. It blocks until then. With the token of an
     * open [control], it shows one of the Mac's own displays, and tells [found] how many there are. Otherwise, this
     * phone becomes one more display.
     */
    public fun hold(
        address: MacAddress,
        screen: Screen,
        control: String? = null,
        found: (Int) -> Unit = {},
        take: (Kind, ByteArray) -> Unit
    ): End {
        val url = HttpUrl.Builder().scheme("https").host(address.host).port(address.port).addPathSegments("v1/display")
        val body = OpenBody(screen.width, screen.height, if (screen.isLow) "low" else "high")
        val message = json.encodeToString(OpenMessage(1, "display.open", "msg_${UUID.randomUUID()}", body))
        return try {
            val request = Request.Builder().url(url.build()).post(message.toRequestBody(jsonType))
            // The pointer comes from here, so it would be late in the picture. This phone draws it.
            control?.let {
                request.header("Control-Token", it).header("Pointer", "phone").header("Display", "${screen.number}")
            }
            val call = client.newCall(request.build())
            this.call = call
            call.execute().use { response ->
                if (response.isSuccessful) {
                    // Earlier versions of the Mac app do not say it, and show only the main one.
                    found(response.header("Displays")?.toIntOrNull() ?: 1)
                    read(response.body.source(), take)
                }
                if (response.code == CONFLICT && control != null) End.NOT_ALLOWED else End.OVER
            }
        } catch (_: IOException) {
            End.LOST
        }
    }

    private fun read(source: BufferedSource, take: (Kind, ByteArray) -> Unit) {
        while (!source.exhausted()) {
            val kind = Kind.entries.getOrNull(source.readByte().toInt()) ?: throw IOException("An unknown part")
            val length = source.readInt()
            if (length !in 0..LONGEST) throw IOException("A part that is too long")
            take(kind, source.readByteArray(length.toLong()))
        }
    }

    /** Also works from another thread. */
    public fun hangUp() {
        call?.cancel()
    }

    @Serializable
    private data class OpenMessage(val v: Int, val type: String, val id: String, val body: OpenBody)

    @Serializable
    private data class OpenBody(val width: Int, val height: Int, val quality: String)

    private companion object {
        const val LONGEST = 4_194_304
        const val CONFLICT = 409
    }
}
