package bringback.link

import java.util.Base64
import java.util.UUID
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

/** What this phone says on its open line. See `protocol/schemas/phone.ready.schema.json` and `drag.*`. */
public sealed interface LiveMessage {
    /** We take files at this port now. */
    public data class Ready(val port: Int) : LiveMessage

    /** [preview] is a small JPEG of at most [LONGEST_PREVIEW] bytes. */
    public class DragStart(
        public val dragId: String,
        public val name: String,
        public val count: Int,
        public val preview: ByteArray?
    ) : LiveMessage

    /** Both go from 0 to 1: from the left edge to the right, and from this phone to the Mac. */
    public data class DragMove(val dragId: String, val across: Float, val out: Float) : LiveMessage

    public data class DragEnd(val dragId: String, val dropped: Boolean) : LiveMessage

    /** How the Mac finds this phone from anywhere: its key in iroh. */
    public data class Anywhere(val id: String) : LiveMessage

    /** How full this phone is, from 0 to 100. Only after [LiveNews.Battery], because an earlier Mac hangs up on it. */
    public data class Battery(val level: Int, val isCharging: Boolean) : LiveMessage

    /** For the Mac's pointer or keyboard, with the token of an open control. */
    public data class Input(val token: String, val what: ControlInput) : LiveMessage

    /** The Mac should use this phone from now on, and not another saved one. */
    public data object Take : LiveMessage

    /** The person has unpaired on this phone. */
    public data object Unpaired : LiveMessage

    public companion object {
        public const val LONGEST_PREVIEW: Int = 60_000

        public fun newDragId(): String = "drag_${UUID.randomUUID()}"

        /** Whether [text] is the Mac saying that the person has unpaired there. */
        internal fun isUnpaired(text: String): Boolean = try {
            val message = strictJson.decodeFromString<Envelope<EmptyBody>>(text)
            message.v == 1 && message.type == UNPAIRED && message.id.startsWith("msg_")
        } catch (_: IllegalArgumentException) {
            false
        }
    }
}

@Serializable
private data class Envelope<T>(val v: Int, val type: String, val id: String, val body: T)

@Serializable
private class EmptyBody

@Serializable
private data class AnywhereHello(val id: String)

@Serializable
private data class BatteryBody(val level: Int, val charging: Boolean)

@Serializable
private data class ReadyBody(val port: Int)

@Serializable
private data class StartBody(
    @SerialName("drag_id") val dragId: String,
    val name: String,
    val count: Int,
    val preview: String? = null
)

@Serializable
private data class MoveBody(@SerialName("drag_id") val dragId: String, val across: Double, val out: Double)

@Serializable
private data class EndBody(@SerialName("drag_id") val dragId: String, val dropped: Boolean)

private const val UNPAIRED = "pair.end"

internal val json = Json(strictJson) { explicitNulls = false }

internal fun LiveMessage.encode(): String = when (this) {
    is LiveMessage.Ready -> wrap("phone.ready", ReadyBody(port))
    is LiveMessage.DragStart -> wrap(
        "drag.start",
        StartBody(
            dragId,
            FileOffer.safeName(name),
            count.coerceIn(1, 100),
            preview?.takeIf { it.size in 3..LiveMessage.LONGEST_PREVIEW }?.let(Base64.getEncoder()::encodeToString)
        )
    )
    is LiveMessage.DragMove -> wrap("drag.move", MoveBody(dragId, share(across), share(out)))
    is LiveMessage.DragEnd -> wrap("drag.end", EndBody(dragId, dropped))
    is LiveMessage.Anywhere -> wrap("anywhere.hello", AnywhereHello(id))
    is LiveMessage.Battery -> wrap("phone.battery", BatteryBody(level.coerceIn(0, 100), isCharging))
    is LiveMessage.Input -> wrap("control.input", what.body(token))
    LiveMessage.Take -> wrap("phone.take", EmptyBody())
    LiveMessage.Unpaired -> wrap(UNPAIRED, EmptyBody())
}

/** Three digits are more than a screen can show. */
private fun share(value: Float): Double = Math.round(value.coerceIn(0f, 1f) * 1000) / 1000.0

private inline fun <reified T> wrap(type: String, body: T): String =
    json.encodeToString(Envelope(1, type, "msg_${UUID.randomUUID()}", body))
