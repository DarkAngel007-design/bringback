package bringback.link

import java.util.UUID
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException

/** A file that this phone wants to send. See `protocol/schemas/file.offer.schema.json`. */
@Serializable
internal data class FileOffer(
    @SerialName("file_id") val id: String,
    val name: String,
    @SerialName("size_bytes") val size: Long,
    val sha256: String,
    @SerialName("mime_type") val mimeType: String,
    @SerialName("share_action") val shareAction: String? = null
) {
    @Serializable
    internal data class Message(
        val v: Int,
        val type: String,
        val id: String,
        val body: FileOffer,
        @SerialName("job_id") val jobId: String? = null
    )

    fun message(): String {
        val message = Message(v = 1, type = "file.offer", id = "msg_${UUID.randomUUID()}", body = this)
        return withoutNulls.encodeToString(message)
    }

    companion object {
        private val withoutNulls = kotlinx.serialization.json.Json(strictJson) { explicitNulls = false }

        /** Reads a whole `file.offer` message, and refuses anything the schema refuses. */
        fun read(text: String): FileOffer? {
            val message = try {
                strictJson.decodeFromString<Message>(text)
            } catch (_: IllegalArgumentException) {
                return null
            }
            val body = message.body
            val isRight = message.v == 1 &&
                message.type == "file.offer" &&
                isId(message.id, "msg_") &&
                (message.jobId == null || isId(message.jobId, "job_")) &&
                isId(body.id, "file_") &&
                isSafe(body.name) &&
                body.size in 0..LARGEST &&
                Fingerprint.parse(body.sha256) != null &&
                body.mimeType.length in 3..127 &&
                anyMimeType.matches(body.mimeType) &&
                body.shareAction in setOf(null, "open", "transcribe")
            return body.takeIf { isRight }
        }

        internal fun isId(text: String, prefix: String) =
            text.startsWith(prefix) && text.length in 6..64 && safeId.matches(text)

        /** A bare name, never a path. */
        private fun isSafe(name: String) = name.codePointCount(0, name.length) in 1..255 &&
            name != "." &&
            name != ".." &&
            name.none { it == '/' || it == '\\' || it < ' ' || it == '\u007f' }

        /** As the schema says. It also leaves room to calculate with. */
        const val LARGEST = 9_007_199_254_740_991L

        // Turned around or invisible, so "photo\u202Egpj.apk" would look like a picture.
        private val tricks = Regex(
            "[\\u0080-\\u009f\\u00ad\\u061c\\u200b\\u200e\\u200f\\u2028-\\u202e\\u2060\\u2066-\\u2069\\ufeff]"
        )

        /** The name as it is shown and saved here. A dot at the start would hide the file. */
        fun cleanName(name: String): String {
            val clean = tricks.replace(name, "")
            return if (clean.isBlank()) {
                "file"
            } else if (clean.startsWith(".")) {
                "_$clean"
            } else {
                clean
            }
        }

        fun newId(): String = "file_${UUID.randomUUID()}"

        /** A bare name that every system accepts. Other apps may hand us anything. */
        fun safeName(name: String): String {
            val clean = name.replace(Regex("[/\\\\\\u0000-\\u001f\\u007f]"), "_")
            if (clean.isBlank() || clean == "." || clean == "..") return "file"
            val length = clean.codePointCount(0, clean.length)
            if (length <= LONGEST_NAME) return clean
            // Shorten the middle, so that the ending still says what kind of file it is.
            val ending = clean.substringAfterLast('.', "").take(20).let { if (it.isEmpty()) "" else ".$it" }
            return clean.substring(0, clean.offsetByCodePoints(0, LONGEST_NAME - ending.length)) + ending
        }

        fun safeType(type: String?): String =
            type?.lowercase()?.takeIf { it.length in 3..127 && mimeType.matches(it) } ?: "application/octet-stream"

        // File systems count bytes, and one letter can take four of them.
        private const val LONGEST_NAME = 120
        private val safeId = Regex("[0-9A-Za-z_-]+")
        private val anyMimeType = Regex("[a-z]+/[0-9A-Za-z!#$&^_.+/-]*")
        private val mimeType = Regex("[a-z]+/[0-9a-z!#$&^_.+-]+")
    }
}

/** The Mac's answer. See `protocol/schemas/file.reply.schema.json`. */
internal sealed interface FileReply {
    fun http(): PhoneReply {
        val fields = when (this) {
            is Send -> Fields(v = 1, state = "send", offset = offset)
            Done -> Fields(v = 1, state = "done")
            is Refused -> Fields(v = 1, state = "refused", message = message, nextStep = nextStep)
        }
        return PhoneReply(if (this is Refused) 409 else 200, withoutNulls.encodeToString(fields))
    }

    /** Send the bytes from here on. Zero means from the start. */
    data class Send(val offset: Long) : FileReply

    data object Done : FileReply

    data class Refused(val message: String, val nextStep: String) : FileReply

    @Serializable
    private data class Fields(
        val v: Int,
        val state: String,
        val offset: Long? = null,
        val message: String? = null,
        @SerialName("next_step") val nextStep: String? = null
    )

    companion object {
        private val withoutNulls = kotlinx.serialization.json.Json(strictJson) { explicitNulls = false }

        /** Null if the answer makes no sense. */
        fun read(text: String): FileReply? {
            val fields = try {
                strictJson.decodeFromString<Fields>(text)
            } catch (_: SerializationException) {
                return null
            }
            if (fields.v != 1) return null
            return when (fields.state) {
                "send" -> fields.offset?.takeIf { it >= 0 }?.let(::Send)
                "done" -> Done
                "refused" ->
                    if (fields.message.isNullOrBlank() || fields.nextStep.isNullOrBlank()) {
                        null
                    } else {
                        Refused(fields.message, fields.nextStep)
                    }
                else -> null
            }
        }
    }
}
