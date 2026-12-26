package bringback.app

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class LandingTest {
    @Test
    fun `only the latest file lands, and only once`() {
        assertNull(nextToLand(emptyList(), emptySet()))
        assertEquals("c", nextToLand(listOf("c", "b", "a"), setOf("a")))
        assertNull(nextToLand(listOf("c", "b", "a"), setOf("a", "b", "c")))
        // It was removed from the list, so an old one is the first now.
        assertNull(nextToLand(listOf("b", "a"), setOf("a", "b", "c")))
    }
}
