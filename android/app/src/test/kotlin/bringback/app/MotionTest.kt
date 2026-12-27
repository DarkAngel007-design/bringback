package bringback.app

import androidx.compose.ui.geometry.Offset
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class MotionTest {
    @Test
    fun `the cord snaps only when the two really move apart`() {
        fun tight(x: Float, y: Float, held: Held) = strain(Offset(x, y), held, usual = 130f, limit = 90f)
        assertEquals(0f, tight(0f, 0f, Held.MAC))
        assertEquals(1f, tight(90f, 0f, Held.MAC), 0.001f)
        assertEquals(1f, tight(-90f, 0f, Held.PHONE), 0.001f)
        // Pushing one into the other does not count as pulling.
        assertEquals(0f, tight(-90f, 0f, Held.MAC))
        assertEquals(0f, tight(90f, 0f, Held.PHONE))
        assertTrue(tight(40f, 40f, Held.MAC) in 0.3f..0.8f)
    }

    private fun Drift.run(seconds: Float, finger: Offset? = null): Set<Int> {
        val touched = mutableSetOf<Int>()
        repeat((seconds * 60).toInt()) { touched += step(1 / 60f, 400f, 800f, finger, Offset.Zero) }
        return touched
    }

    @Test
    fun `floating things find their place, give way to a finger and come back`() {
        val home = Offset(100f, 400f)
        val drift = Drift(listOf(Offset(0.25f, 0.5f)))
        drift.start(400f, 800f)
        drift.run(6f)
        assertTrue((drift.place(0) - home).getDistance() < 20f)

        assertEquals(setOf(0), drift.run(0.5f, finger = drift.place(0)))
        val away = (drift.place(0) - home).getDistance()
        assertTrue(away > 40f, "only $away")

        drift.run(6f)
        assertTrue((drift.place(0) - home).getDistance() < 20f)
    }

    @Test
    fun `only far up or a quick flick up sends it`() {
        assertEquals(0f, slidOut(-50f, 200f))
        assertEquals(0.5f, slidOut(100f, 200f))
        assertEquals(1f, slidOut(500f, 200f))
        fun thrown(up: Float, speed: Float) = isThrown(up, speed, farEnough = 200f, flick = 1000f)
        assertTrue(thrown(up = 210f, speed = 0f))
        assertTrue(thrown(up = 60f, speed = 1500f))
        assertTrue(!thrown(up = 150f, speed = 100f))
        // Trembling fingers and flicks downwards do nothing.
        assertTrue(!thrown(up = 5f, speed = 5000f))
        assertTrue(!thrown(up = 100f, speed = -5000f))
    }
}
