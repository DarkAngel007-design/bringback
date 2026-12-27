package bringback.link

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/** What a finger or the keyboard does on the Mac. See `protocol/schemas/control.input.schema.json`. */
public sealed interface ControlInput {
    /** In points, as the person sees them on the Mac. */
    public data class Move(val across: Float, val down: Float) : ControlInput

    /** Shares of the main display, from its top left corner. */
    public data class Place(val across: Float, val down: Float) : ControlInput

    public data class Scroll(val across: Float, val down: Float) : ControlInput

    public data object Click : ControlInput

    public data object RightClick : ControlInput

    /** To drag something along, until [Release]. */
    public data object Press : ControlInput

    public data object Release : ControlInput

    public data class Text(val text: String) : ControlInput

    public data class KeyPress(val key: Key) : ControlInput

    /** A [Click], [Text] or [KeyPress], while these are held. */
    public data class With(val held: Set<Held>, val input: ControlInput) : ControlInput

    /** What macOS does for several fingers on its own trackpad. */
    public data class Gesture(val what: What) : ControlInput

    public enum class What(internal val word: String) {
        MISSION_CONTROL("mission_control"),
        APP_WINDOWS("app_windows"),
        NEXT_SPACE("next_space"),
        PREVIOUS_SPACE("previous_space"),
        SHOW_DESKTOP("show_desktop"),
        APPS("apps"),
        ZOOM_IN("zoom_in"),
        ZOOM_OUT("zoom_out")
    }

    public enum class Key(internal val word: String) {
        RETURN("return"),
        DELETE("delete"),
        ESCAPE("escape"),
        TAB("tab"),
        LEFT("left"),
        RIGHT("right"),
        UP("up"),
        DOWN("down"),
        SPACE("space"),
        FORWARD_DELETE("forward_delete"),
        HOME("home"),
        END("end"),
        PAGE_UP("page_up"),
        PAGE_DOWN("page_down"),
        F1("f1"),
        F2("f2"),
        F3("f3"),
        F4("f4"),
        F5("f5"),
        F6("f6"),
        F7("f7"),
        F8("f8"),
        F9("f9"),
        F10("f10"),
        F11("f11"),
        F12("f12"),
        PLAY_PAUSE("play_pause")
    }

    /** In the order in which a Mac shows them. */
    public enum class Held(internal val word: String) {
        CONTROL("control"),
        OPTION("option"),
        SHIFT("shift"),
        COMMAND("command")
    }
}

@Serializable
internal data class InputBody(
    val token: String,
    @SerialName("do") val action: String,
    val x: Double? = null,
    val y: Double? = null,
    val text: String? = null,
    val key: String? = null,
    val gesture: String? = null,
    val with: List<String>? = null
)

internal fun ControlInput.body(token: String): InputBody = when (this) {
    is ControlInput.Move -> InputBody(token, "move", short(across), short(down))
    is ControlInput.Place -> InputBody(token, "at", share(across), share(down))
    is ControlInput.Scroll -> InputBody(token, "scroll", short(across), short(down))
    ControlInput.Click -> InputBody(token, "click")
    ControlInput.RightClick -> InputBody(token, "right_click")
    ControlInput.Press -> InputBody(token, "down")
    ControlInput.Release -> InputBody(token, "up")
    is ControlInput.Text -> InputBody(token, "text", text = text)
    is ControlInput.Gesture -> InputBody(token, "gesture", gesture = what.word)
    is ControlInput.With -> input.body(token).copy(with = held.map { it.word }.ifEmpty { null })
    is ControlInput.KeyPress -> InputBody(token, "key", key = key.word)
}

private fun short(value: Float): Double = Math.round(value.coerceIn(-10_000f, 10_000f) * 100) / 100.0

/** Five digits, because a large display has more than a thousand points. */
private fun share(value: Float): Double = Math.round(value.coerceIn(0f, 1f) * 100_000) / 100_000.0
