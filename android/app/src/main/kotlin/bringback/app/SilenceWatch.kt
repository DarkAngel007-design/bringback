package bringback.app

import java.nio.ByteBuffer

/**
 * Notices when Android hands out nothing but zeros. It does that without a word while it does not let an app hear, for
 * example while a call is still being set up, and some phones stay like that until the recording begins again. In the
 * quietest room, a real microphone still has a little noise.
 */
class SilenceWatch(rate: Int) {
    private val long = rate * 6 / 10
    private var silent = 0
    private var tries = 0

    /** True if it is time to begin again. Not for ever, because somebody may have turned all microphones off. */
    fun isDeaf(piece: ByteBuffer): Boolean {
        val samples = piece.asReadOnlyBuffer().order(piece.order()).asShortBuffer()
        var hasSound = false
        while (samples.hasRemaining()) if (samples.get() != 0.toShort()) hasSound = true
        if (hasSound) {
            silent = 0
            tries = 0
            return false
        }
        silent += samples.limit()
        // Longer each time: after 0.6 seconds, then 1.2, and so on.
        if (tries >= MOST || silent < long * (tries + 1)) return false
        silent = 0
        tries++
        return true
    }

    private companion object {
        const val MOST = 6
    }
}
