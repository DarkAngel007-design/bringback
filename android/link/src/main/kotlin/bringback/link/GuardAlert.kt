package bringback.link

import java.util.Base64
import kotlinx.serialization.Serializable

/**
 * Somebody was at the Mac while it was locked. [at] is in seconds since 1970, and [photo] is a JPEG, if there is one.
 * The same [id] again is the same alert. See `protocol/schemas/guard.alert.schema.json`.
 */
public class GuardAlert internal constructor(
    public val id: String,
    public val what: What,
    public val at: Long,
    public val photo: ByteArray?
) {
    public enum class What(public val word: String) {
        TOUCHED("touched"),
        WRONG_PASSWORD("wrong_password"),
        UNPLUGGED("unplugged"),
        LID_OPENED("lid_opened"),
        LID_CLOSED("lid_closed"),

        /** With the right password or a finger, at the Mac itself. */
        UNLOCKED("unlocked")
    }

    @Serializable
    private data class Message(val v: Int, val type: String, val id: String, val body: Body)

    @Serializable
    private data class Body(val what: String, val at: Long, val photo: String? = null)

    internal companion object {
        /** A photo takes a third more as text. */
        const val LONGEST_MESSAGE = 4_100_000
        private val ids = Regex("msg_[A-Za-z0-9_-]{2,60}")

        /** Null for anything that the schema refuses. */
        fun read(json: String): GuardAlert? = try {
            val message = strictJson.decodeFromString<Message>(json)
            val body = message.body
            val what = What.entries.find { it.word == body.what }
            val photo = body.photo?.let(Base64.getDecoder()::decode)
            when {
                message.v != 1 || message.type != "guard.alert" || !ids.matches(message.id) -> null
                what == null || body.at < 0 || photo?.isPicture() == false -> null
                else -> GuardAlert(message.id, what, body.at, photo)
            }
        } catch (_: IllegalArgumentException) {
            null
        }

        /** Every JPEG begins like this. */
        private fun ByteArray.isPicture() = size > 2 && this[0] == 0xFF.toByte() && this[1] == 0xD8.toByte()
    }
}
