package bringback.link

import bringback.link.ScreenLine.Kind
import java.io.IOException
import java.nio.ByteBuffer
import java.util.UUID
import java.util.concurrent.TimeUnit
import kotlinx.serialization.Serializable
import okhttp3.Call
import okhttp3.HttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.toRequestBody
import okio.BufferedSink

/** This phone as the Mac's speaker or microphone. One line for each. See "Sound" in `protocol/README.md`. */
public class SoundLine(identity: PhoneIdentity, mac: Fingerprint) {
    public enum class End {
        /** It was hung up here, or the control was closed. */
        OVER,

        /** The Mac cannot do it, because something is missing there. */
        MISSING,

        /** The connection broke, or there never was one. */
        LOST
    }

    private val client = LinkTls.client(identity, mac).newBuilder()
        .connectTimeout(5, TimeUnit.SECONDS)
        // The Mac says something every second, also while it plays nothing.
        .readTimeout(10, TimeUnit.SECONDS)
        .writeTimeout(10, TimeUnit.SECONDS)
        .retryOnConnectionFailure(false)
        .build()

    @Volatile
    private var call: Call? = null

    @Volatile
    private var isHungUp = false

    /** Hands everything that the Mac plays to [play] until it is over. It blocks until then. */
    public fun listen(address: MacAddress, isLow: Boolean, control: String, play: (ByteArray) -> Unit): End {
        val message = OpenMessage(1, "sound.open", "msg_${UUID.randomUUID()}", OpenBody(if (isLow) "low" else "high"))
        val body = json.encodeToString(message).toRequestBody(jsonType)
        return go(address, "sound", control, body) { response ->
            val source = response.source()
            while (!source.exhausted()) {
                val kind = Kind.entries.getOrNull(source.readByte().toInt()) ?: throw IOException("An unknown part")
                val length = source.readInt()
                if (length !in 0..LONGEST) throw IOException("A part that is too long")
                val content = source.readByteArray(length.toLong())
                if (kind == Kind.SOUND) play(content)
            }
        }
    }

    /** Sends whatever [record] has, piece by piece, until it has null. It blocks until then. */
    public fun speak(address: MacAddress, control: String, record: () -> ByteBuffer?): End {
        val body = object : RequestBody() {
            override fun contentType() = "application/octet-stream".toMediaType()

            override fun isOneShot() = true

            override fun writeTo(sink: BufferedSink) {
                while (!isHungUp) {
                    val piece = record() ?: break
                    sink.writeByte(Kind.SOUND.ordinal).writeInt(piece.remaining())
                    sink.write(piece)
                    sink.flush()
                }
            }
        }
        return go(address, "microphone", control, body) {}
    }

    private fun go(
        address: MacAddress,
        what: String,
        control: String,
        body: RequestBody,
        read: (okhttp3.ResponseBody) -> Unit
    ): End {
        val url = HttpUrl.Builder().scheme("https").host(address.host).port(address.port).addPathSegments("v1/$what")
        val request = Request.Builder().url(url.build()).header("Control-Token", control).post(body).build()
        return try {
            val call = client.newCall(request)
            this.call = call
            if (isHungUp) return End.OVER
            call.execute().use { response ->
                if (response.isSuccessful) read(response.body)
                if (response.code == CONFLICT) End.MISSING else End.OVER
            }
        } catch (_: IOException) {
            if (isHungUp) End.OVER else End.LOST
        }
    }

    /** Also works from another thread, and before the call has begun. */
    public fun hangUp() {
        isHungUp = true
        call?.cancel()
    }

    @Serializable
    private data class OpenMessage(val v: Int, val type: String, val id: String, val body: OpenBody)

    @Serializable
    private data class OpenBody(val quality: String)

    public companion object {
        /** Samples per second of the voice, with one channel and two bytes each. */
        public const val VOICE_RATE: Int = 24_000
        private const val LONGEST = 1_048_576
        private const val CONFLICT = 409
    }
}
