package bringback.app

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import bringback.link.Desk
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull

/** The frame on the phone has to be the same part of the Mac. */
class LookTest {
    private val room = Size(800f, 1000f)
    private val look = Look().apply { shape = 1.6f }

    private fun assertArea(x: Float, y: Float, width: Float, height: Float, area: Desk.Area?) {
        val now = assertNotNull(area)
        for ((expected, found) in listOf(x to now.x, y to now.y, width to now.width, height to now.height)) {
            assertEquals(expected, found, 0.001f)
        }
    }

    @Test
    fun `without zoom, the picture lies in the middle`() {
        // 800 × 500, with 250 of black above and below.
        assertArea(0f, 0f, 1f, 1f, look.area(Rect(0f, 250f, 800f, 750f), room))
        assertArea(0.25f, 0.5f, 0.5f, 0.25f, look.area(Rect(200f, 500f, 600f, 625f), room))
    }

    @Test
    fun `what lies beside the picture is cut off`() {
        assertArea(0f, 0f, 0.5f, 0.5f, look.area(Rect(-50f, 0f, 400f, 500f), room))
        assertNull(look.area(Rect(0f, 10f, 800f, 240f), room))
    }

    @Test
    fun `it counts what is seen, however close`() {
        look.zoom = 2f
        look.pointer = Offset(0f, 0f)
        // 1600 × 1000 now, and only the left half of it fits.
        assertArea(0f, 0f, 0.5f, 1f, look.area(Rect(0f, 0f, 800f, 1000f), room))
        look.pointer = Offset(1f, 1f)
        assertArea(0.5f, 0f, 0.5f, 1f, look.area(Rect(0f, 0f, 800f, 1000f), room))
    }
}
