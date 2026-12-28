package bringback.app

import kotlin.test.Test
import kotlin.test.assertEquals

class PictureRoomTest {
    private fun upTo(long: Int, short: Int) = { width: Int, height: Int ->
        maxOf(width, height) <= long && minOf(width, height) <= short
    }

    /** A phone with this limit once crashed, because it was asked for 4K. */
    @Test
    fun `a phone gets no more than its video chip can draw`() {
        val rooms = PictureRoom.all(upTo(1920, 1088))
        assertEquals(PictureRoom(1920, 1088), rooms.first())
        assertEquals(listOf(1920, 1600, 1280), rooms.map { it.width })
    }

    @Test
    fun `a better phone gets a sharper picture`() {
        assertEquals(3840, PictureRoom.all(upTo(4096, 2304)).first().width)
        assertEquals(3200, PictureRoom.all(upTo(3840, 2160)).first().width)
        assertEquals(2400, PictureRoom.all(upTo(2560, 1600)).first().width)
    }

    @Test
    fun `as a display, it keeps its shape`() {
        assertEquals(PictureRoom(2412, 1080), PictureRoom.of(2412, 1080, upTo(4096, 2304)))
        assertEquals(PictureRoom(1920, 856), PictureRoom.of(2412, 1080, upTo(1920, 1088)))
        assertEquals(PictureRoom(1280, 572), PictureRoom.of(2412, 1080) { _, _ -> false })
    }
}
