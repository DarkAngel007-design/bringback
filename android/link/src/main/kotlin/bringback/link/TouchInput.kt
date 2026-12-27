package bringback.link

import kotlinx.serialization.Serializable

/** What the Mac's mouse and keyboard do on this phone. See `protocol/schemas/touch.input.schema.json`. */
public sealed interface TouchInput {
    /** Shares of the screen, from its top left corner as the person holds it. */
    public data class Down(val across: Float, val down: Float) : TouchInput

    public data class Move(val across: Float, val down: Float) : TouchInput

    public data class Up(val across: Float, val down: Float) : TouchInput

    public data object Back : TouchInput

    public data object Home : TouchInput

    public data object Recents : TouchInput

    public data class Text(val text: String) : TouchInput

    public data class Press(val key: Key) : TouchInput

    public data class Change(val edit: Edit) : TouchInput

    public enum class Key { RETURN, DELETE, LEFT, RIGHT, UP, DOWN, TAB }

    public enum class Edit { COPY, PASTE, CUT, SELECT_ALL }
}

private const val LONGEST = 1000

@Serializable
internal data class TouchBody(
    val `do`: String,
    val x: Float? = null,
    val y: Float? = null,
    val text: String? = null,
    val key: String? = null,
    val edit: String? = null
) {
    /** Null for anything that the schema refuses. */
    fun read(): TouchInput? {
        val given = listOfNotNull(x, y, text, key, edit).size
        return when (`do`) {
            "down" -> place(given, TouchInput::Down)
            "move" -> place(given, TouchInput::Move)
            "up" -> place(given, TouchInput::Up)
            "back" -> TouchInput.Back.takeIf { given == 0 }
            "home" -> TouchInput.Home.takeIf { given == 0 }
            "recents" -> TouchInput.Recents.takeIf { given == 0 }
            "text" -> text?.takeIf { given == 1 && it.isNotEmpty() && it.length <= LONGEST }?.let(TouchInput::Text)
            "key" -> TouchInput.Key.entries.find { it.name.lowercase() == key && given == 1 }?.let(TouchInput::Press)
            "edit" -> TouchInput.Edit.entries.find { it.name.lowercase() == edit && given == 1 }
                ?.let(TouchInput::Change)
            else -> null
        }
    }

    private fun place(given: Int, make: (Float, Float) -> TouchInput): TouchInput? =
        if (given == 2 && x != null && y != null && x in 0f..1f && y in 0f..1f) make(x, y) else null
}
