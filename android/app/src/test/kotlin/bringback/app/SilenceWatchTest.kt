package bringback.app

import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse

class SilenceWatchTest {
    private val watch = SilenceWatch(24_000)

    /** 20 milliseconds, as the phone records them. */
    private fun piece(sample: Short) = ByteBuffer.allocate(960).order(ByteOrder.LITTLE_ENDIAN).apply {
        repeat(480) { putShort(if (it == 100) sample else 0) }
        flip()
    }

    private fun deafAfter(pieces: Int) = (1..pieces).filter { watch.isDeaf(piece(0)) }

    @Test
    fun `nothing but zeros means that the recording has to begin again`() {
        assertEquals(listOf(30, 90), deafAfter(100))
    }

    @Test
    fun `a quiet room is not silence`() {
        repeat(200) { assertFalse(watch.isDeaf(piece(1))) }
        assertEquals(listOf(30), deafAfter(40))
    }

    @Test
    fun `it gives up when somebody has turned the microphones off`() {
        assertEquals(6, deafAfter(5_000).size)
    }

    @Test
    fun `the voice itself stays as it was`() {
        val piece = piece(7)
        watch.isDeaf(piece)
        assertEquals(0, piece.position())
        assertEquals(960, piece.remaining())
    }
}
