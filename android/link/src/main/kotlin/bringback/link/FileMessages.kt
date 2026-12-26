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
    @SerialName("mime_type") val mimeType: String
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
        private val mimeType = Regex("[a-z]+/[0-9a-z!#$&^_.+-]+")
    }
}

/** The Mac's answer. See `protocol/schemas/file.reply.schema.json`. */
internal sealed interface FileReply {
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
