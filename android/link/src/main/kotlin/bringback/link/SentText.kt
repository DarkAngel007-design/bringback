package bringback.link

import java.io.IOException
import java.util.UUID
import java.util.concurrent.TimeUnit
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody

/**
 * Text that goes from one device to the other's clipboard. See `protocol/schemas/text.send.schema.json`.
 * [opens] is only ever true for a web link. The other device then opens it as well.
 */
@ConsistentCopyVisibility
public data class SentText internal constructor(
    val text: String,
    val opens: Boolean,
    val calendarDay: String? = null,
    val calendarTime: String? = null
) {
    /** Whether it looks like a code to sign in with, such as 482 913 or G-482913. */
    public val isCode: Boolean
        get() {
            val tight = text.trim().filter { it != ' ' && it != '-' }
            return tight.length in 4..10 &&
                tight.count { it in '0'..'9' } >= 4 &&
                tight.all { it in '0'..'9' || it in 'A'..'Z' }
        }

    internal fun message(): String =
        wire.encodeToString(Message(1, TYPE, "msg_${UUID.randomUUID()}", Body(text, opens, calendarDay, calendarTime)))

    @Serializable
    private data class Message(val v: Int, val type: String, val id: String, val body: Body)

    @Serializable
    private data class Body(
        val text: String,
        val open: Boolean,
        @kotlinx.serialization.SerialName("calendar_day") val day: String? = null,
        @kotlinx.serialization.SerialName("calendar_time") val time: String? = null
    )

    public companion object {
        /** Longer text travels as a file. */
        public const val LONGEST: Int = 10_000

        /** What a message can take at most, when every character is written in its longest form. */
        internal const val LONGEST_MESSAGE = 131_072
        private val wire = kotlinx.serialization.json.Json(strictJson) { explicitNulls = false }
        private const val TYPE = "text.send"
        private const val LONGEST_LINK = 2_048

        /** How much an app may say around a link that it shares. */
        private const val LONGEST_CAPTION = 200
        private val links = Regex("""https?://\S+""", RegexOption.IGNORE_CASE)

        /** Null if it is empty or too long. */
        public fun of(text: String): SentText? =
            if (text.codePointCount(0, text.length) in 1..LONGEST) SentText(text, false) else null

        /** The one web link in what an app shared, such as "Look at this: https://…". */
        public fun linkIn(shared: String): SentText? {
            val link =
                links.findAll(shared).singleOrNull()?.value?.trimEnd('.', ',', ')', '"', '\'', '>') ?: return null
            if (shared.trim().length - link.length > LONGEST_CAPTION || !isLink(link)) return null
            return SentText(link, opens = !isNearby(link))
        }

        /** Null for anything that the schema refuses. */
        internal fun read(json: String): SentText? {
            val message = try {
                strictJson.decodeFromString<Message>(json)
            } catch (_: IllegalArgumentException) {
                return null
            }
            val body = message.body
            if (message.v != 1 || message.type != TYPE || !message.id.startsWith("msg_")) return null
            if (body.open && !isLink(body.text)) return null
            if (body.time != null && body.day == null) return null
            if (body.day != null) {
                if (body.open || body.text.length !in 1..100) return null
                try {
                    java.time.LocalDate.parse(body.day)
                    body.time?.let { java.time.LocalTime.parse(it) }
                } catch (_: java.time.DateTimeException) {
                    return null
                }
            }
            return of(body.text)?.copy(opens = body.open, calendarDay = body.day, calendarTime = body.time)
        }

        /**
         * Whether the link leads to the Mac itself or to a device in the same network, such as the router. Every app
         * on this phone can share a link, so the Mac does not open such a one by itself. It only gets copied.
         */
        internal fun isNearby(link: String): Boolean {
            val host = link.toHttpUrlOrNull()?.host?.trimEnd('.') ?: return true
            if (':' in host) return host == "::1" || host == "::" || nearSix.containsMatchIn(host)
            if (four.matches(host)) return nearFour.containsMatchIn(host)
            // No name ends in a number, so 127.1 and 0x7f.0.0.1 are odd ways to write an address.
            val isOdd = host.substringAfterLast('.').first().isDigit()
            return isOdd || '.' !in host || nearNames.any(host::endsWith)
        }

        private val four = Regex("""\d{1,3}(\.\d{1,3}){3}""")
        private val nearFour = Regex(
            """^(0|10|127|192\.168|169\.254|172\.(1[6-9]|2\d|3[01])|100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7])|2[2-5]\d)\."""
        )
        private val nearSix = Regex("^(f[cd]|fe[89ab]|::ffff:)")
        private val nearNames = listOf(".local", ".localhost", ".lan", ".home", ".internal", ".home.arpa", ".box")

        /** Other kinds of links could start other apps. */
        private fun isLink(text: String) =
            text.length <= LONGEST_LINK && text.none { it.isWhitespace() } && text.toHttpUrlOrNull() != null
    }
}

/** Puts text into the clipboard of the paired Mac. */
public class TextSender(identity: PhoneIdentity, mac: Fingerprint) {
    public enum class End { THERE, AWAY, OLD_MAC }

    private val client = LinkTls.client(identity, mac).newBuilder()
        .connectTimeout(4, TimeUnit.SECONDS)
        .readTimeout(8, TimeUnit.SECONDS)
        .build()

    /** Tries once more if the Mac has moved. It does not wait for the Mac, because old text is of no use. */
    public suspend fun send(text: SentText, locate: suspend () -> MacAddress?): End {
        repeat(2) {
            val address = locate() ?: return End.AWAY
            val url = HttpUrl.Builder().scheme("https").host(address.host).port(address.port)
                .addPathSegments("v1/text").build()
            val request = Request.Builder().url(url).post(text.message().toRequestBody(jsonType)).build()
            try {
                // A Mac that does not know this kind of message answers with nothing in it.
                return if (client.ask(request) == TAKEN) End.THERE else End.OLD_MAC
            } catch (_: IOException) {
                // Look for it again.
            }
        }
        return End.AWAY
    }

    internal companion object {
        const val TAKEN = """{"v":1}"""
    }
}
