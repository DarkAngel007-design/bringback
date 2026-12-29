package bringback.app

import kotlin.test.Test
import kotlin.test.assertEquals

class ShadeTest {
    @Test
    fun `finds what was saved again`() {
        for (shade in Shade.entries) assertEquals(shade, Shade.of(shade.word))
    }

    @Test
    fun `follows the phone until the person has chosen, or if the note is damaged`() {
        assertEquals(Shade.SYSTEM, Shade.of(null))
        assertEquals(Shade.SYSTEM, Shade.of("purple"))
    }
}
