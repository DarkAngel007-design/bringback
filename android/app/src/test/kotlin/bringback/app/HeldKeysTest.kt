package bringback.app

import bringback.link.ControlInput
import bringback.link.ControlInput.Click
import bringback.link.ControlInput.Held.COMMAND
import bringback.link.ControlInput.Held.SHIFT
import bringback.link.ControlInput.Text
import bringback.link.ControlInput.With
import kotlin.test.Test
import kotlin.test.assertEquals

class HeldKeysTest {
    private val keys = HeldKeys()

    @Test
    fun `a tap holds it for one thing`() {
        keys.tap(COMMAND)
        assertEquals(ControlInput.Move(1f, 1f), keys.with(ControlInput.Move(1f, 1f)))
        assertEquals(With(setOf(COMMAND), Text("c")), keys.with(Text("c")))
        assertEquals(Text("c"), keys.with(Text("c")))
    }

    @Test
    fun `two taps hold it until the third`() {
        repeat(2) { keys.tap(COMMAND) }
        keys.tap(SHIFT)
        assertEquals(listOf(SHIFT, COMMAND), keys.now)
        assertEquals(With(setOf(SHIFT, COMMAND), Click), keys.with(Click))
        assertEquals(With(setOf(COMMAND), Click), keys.with(Click))
        keys.tap(COMMAND)
        assertEquals(Click, keys.with(Click))
    }
}
