package bringback.link

import java.nio.ByteBuffer
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

/** Reads messages strictly: an unknown or missing field is an error. */
internal val strictJson: Json = Json { encodeDefaults = true }

/**
 * What the QR code on the Mac says. See `protocol/schemas/pair.qr.schema.json`.
 *
 * It holds the one-time secret, so never log it.
 */
public class PairingOffer private constructor(
    internal val hosts: List<String>,
    internal val port: Int,
    /** The key of the Mac that shows the code. */
    public val mac: Fingerprint,
    internal val secret: String
) {
    /**
     * The six digits that both screens show. They are never sent. `protocol/examples/pairing-codes.json`
     * has examples that every language must agree on.
     */
    internal fun code(phone: Fingerprint): String = pairingCode(mac, phone, secret)

    /** What a scanned code turned out to be. */
    public sealed interface Scan {
        public class Offer(public val offer: PairingOffer) : Scan

        /** Any other QR code, such as a web address on a poster. */
        public data object SomethingElse : Scan

        /** Our code, but from a version of the Mac app that this one cannot talk to. */
        public data object OtherVersion : Scan
    }

    @Serializable
    private data class Fields(val v: Int, val hosts: List<String>, val port: Int, val key: String, val secret: String)

    public companion object {
        private val host = Regex("[0-9A-Za-z.:-]{2,64}")
        private val secret = Regex("[0-9a-f]{32}")

        public fun read(text: String): Scan {
            val version = try {
                val values = strictJson.parseToJsonElement(text).jsonObject
                if ("secret" !in values || "hosts" !in values) return Scan.SomethingElse
                values["v"]?.jsonPrimitive?.intOrNull
            } catch (_: SerializationException) {
                return Scan.SomethingElse
            } catch (_: IllegalArgumentException) {
                return Scan.SomethingElse
            }
            if (version != 1) return Scan.OtherVersion
            val fields = try {
                strictJson.decodeFromString<Fields>(text)
            } catch (_: SerializationException) {
                return Scan.SomethingElse
            }
            val key = Fingerprint.parse(fields.key)
            val isValid = key != null &&
                fields.hosts.size in 1..8 &&
                fields.hosts.distinct().size == fields.hosts.size &&
                fields.hosts.all(host::matches) &&
                fields.port in 1..65535 &&
                secret.matches(fields.secret)
            if (!isValid) return Scan.SomethingElse
            return Scan.Offer(PairingOffer(fields.hosts, fields.port, key, fields.secret))
        }
    }
}

internal fun pairingCode(mac: Fingerprint, phone: Fingerprint, secret: String): String {
    val hmac = Mac.getInstance("HmacSHA256")
    hmac.init(SecretKeySpec(secret.hexToByteArray(), "HmacSHA256"))
    val hash = hmac.doFinal("bringback pairing v1".encodeToByteArray() + mac.bytes + phone.bytes)
    val number = ByteBuffer.wrap(hash).long.toULong() % 1_000_000uL
    return number.toString().padStart(6, '0')
}

/** See `protocol/schemas/pair.request.schema.json`. */
@Serializable
internal data class PairRequest(val v: Int, val secret: String, val name: String)

/** See `protocol/schemas/pair.reply.schema.json`. */
@Serializable
internal data class PairReply(
    val v: Int,
    val state: State,
    val message: String? = null,
    @SerialName("next_step") val nextStep: String? = null
) {
    @Serializable
    enum class State {
        @SerialName("compare")
        COMPARE,

        @SerialName("paired")
        PAIRED,

        @SerialName("refused")
        REFUSED
    }

    companion object {
        /** Null if the schema would refuse it. */
        fun read(text: String): PairReply? {
            val reply = try {
                strictJson.decodeFromString<PairReply>(text)
            } catch (_: SerializationException) {
                return null
            }
            val texts = listOf(reply.message, reply.nextStep)
            val isComplete = reply.state != State.REFUSED || texts.all { it != null }
            return reply.takeIf { it.v == 1 && isComplete && texts.all { text -> text == null || isShowable(text) } }
        }

        private fun isShowable(text: String) = text.isNotBlank() && text.length <= 4000
    }
}

/** The Mac shows this name beside the digits. It refuses names that could hide or reorder text. */
internal fun safeDeviceName(name: String): String {
    val hidden = Regex("[\\u0000-\\u001f\\u007f-\\u009f\\u200b-\\u200f\\u2028-\\u202e\\u2066-\\u2069]")
    val clean = hidden.replace(name, "").trim()
    val end = clean.offsetByCodePoints(0, minOf(64, clean.codePointCount(0, clean.length)))
    return clean.substring(0, end).ifBlank { "Android phone" }
}
