package bringback.app

import androidx.compose.runtime.mutableStateMapOf
import bringback.link.ControlInput
import bringback.link.ControlInput.Held

/**
 * ⌘ ⌥ ⌃ ⇧ for somebody with one thumb. A tap holds the key for whatever comes next, and a second tap until it is
 * tapped again.
 */
class HeldKeys {
    enum class Hold { OFF, ONCE, LOCKED }

    private val holds = mutableStateMapOf<Held, Hold>()

    /** In the order in which a Mac shows them. */
    val now: List<Held> get() = Held.entries.filter { of(it) != Hold.OFF }

    fun of(key: Held): Hold = holds[key] ?: Hold.OFF

    fun tap(key: Held) {
        holds[key] = when (of(key)) {
            Hold.OFF -> Hold.ONCE
            Hold.ONCE -> Hold.LOCKED
            Hold.LOCKED -> Hold.OFF
        }
    }

    fun letGo(key: Held) {
        holds.remove(key)
    }

    /** What to press on the Mac. The pointer can move meanwhile without letting go of anything. */
    fun with(input: ControlInput): ControlInput {
        val held = now.toSet()
        if (held.isEmpty() || !input.canBeHeld) return input
        now.filter { of(it) == Hold.ONCE }.forEach(::letGo)
        return ControlInput.With(held, input)
    }

    private val ControlInput.canBeHeld: Boolean
        get() = this == ControlInput.Click || this is ControlInput.Text || this is ControlInput.KeyPress
}
