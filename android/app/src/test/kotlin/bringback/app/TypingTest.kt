package bringback.app

import bringback.link.ControlInput
import bringback.link.ControlInput.Key
import bringback.link.ControlInput.KeyPress
import bringback.link.ControlInput.Text
import kotlin.test.Test
import kotlin.test.assertEquals

class TypingTest {
    private fun check(before: String, after: String, vararg expected: ControlInput) =
        assertEquals(expected.toList(), typed(START + before, START + after))

    @Test
    fun `new letters are typed, and only they`() = check("Hel", "Hello", Text("lo"))

    @Test
    fun `a corrected word is typed again from where it differs`() =
        check("teh", "the ", KeyPress(Key.DELETE), KeyPress(Key.DELETE), Text("he "))

    @Test
    fun `an emoji takes one press to delete`() = check("a👋", "a", KeyPress(Key.DELETE))

    @Test
    fun `a new line is the return key`() = check("a", "a\nb", KeyPress(Key.RETURN), Text("b"))

    @Test
    fun `deleting works in an empty field`() = assertEquals(listOf(KeyPress(Key.DELETE)), typed(START, ""))
}
