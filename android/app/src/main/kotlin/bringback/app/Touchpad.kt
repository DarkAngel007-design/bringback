package bringback.app

import androidx.compose.ui.geometry.Offset
import kotlin.math.abs
import kotlin.math.max

/**
 * Turns fingers into what a trackpad does. It knows nothing of screens or networks.
 *
 * One finger moves, and a tap clicks. A tap and then holding on drags. Two fingers scroll or zoom, and a tap
 * with two is a right click.
 */
class Touchpad(private val slop: Float, private val pad: Pad) {
    /** All distances are in pixels of this phone. */
    interface Pad {
        fun move(by: Offset)

        fun scroll(by: Offset)

        /** [factor] above 1 makes it larger. */
        fun zoom(factor: Float)

        fun click()

        fun rightClick()

        fun press()

        fun release()
    }

    private enum class Doing { NOTHING, MOVING, DRAGGING, SCROLLING, ZOOMING }

    private var doing = Doing.NOTHING
    private var most = 0
    private var began = 0L
    private var ended = Long.MIN_VALUE / 2
    private var wasTap = false
    private var middle = Offset.Zero
    private var spread = 0f
    private var way = Offset.Zero
    private var stretch = 0f

    /** Call with every finger that is down, whenever something has changed. Empty when the last one is gone. */
    fun touch(fingers: List<Offset>, time: Long) {
        if (fingers.isEmpty()) return lift(time)
        val count = fingers.size
        val nowMiddle = fingers.reduce(Offset::plus) / count.toFloat()
        val nowSpread = if (count < 2) 0f else (fingers[0] - fingers[1]).getDistance()
        if (most == 0) {
            began = time
            way = Offset.Zero
            stretch = 0f
        }
        if (count != fingersBefore) {
            // Another finger came or went, so the middle jumps. That is no movement.
            fingersBefore = count
            most = max(most, count)
        } else {
            go(count, nowMiddle - middle, nowSpread)
        }
        middle = nowMiddle
        spread = nowSpread
    }

    private var fingersBefore = 0

    private fun go(count: Int, by: Offset, nowSpread: Float) {
        way += by
        if (count >= 2 && spread > 0f) stretch += nowSpread - spread
        if (doing == Doing.NOTHING) doing = begin(count) ?: return
        when (doing) {
            Doing.MOVING, Doing.DRAGGING -> if (count == 1) pad.move(by)
            Doing.SCROLLING -> if (count >= 2) pad.scroll(by)
            Doing.ZOOMING -> if (count >= 2 && spread > 0f) pad.zoom(nowSpread / spread)
            Doing.NOTHING -> Unit
        }
    }

    /** Null as long as it may still become a tap. */
    private fun begin(count: Int): Doing? {
        val far = way.getDistance()
        return when {
            count >= 2 && abs(stretch) > slop && abs(stretch) > far -> Doing.ZOOMING
            far <= slop -> null
            count >= 2 -> Doing.SCROLLING
            // Two fingers have come together, and one has left already. It does not move the pointer.
            most >= 2 -> Doing.SCROLLING
            wasTap && began - ended < AGAIN -> Doing.DRAGGING.also { pad.press() }
            else -> Doing.MOVING
        }
    }

    private fun lift(time: Long) {
        if (most == 0) return
        wasTap = false
        when {
            doing == Doing.DRAGGING -> pad.release()
            doing != Doing.NOTHING || time - began > TAP -> Unit
            most == 1 -> {
                pad.click()
                wasTap = true
            }
            most == 2 -> pad.rightClick()
        }
        ended = time
        doing = Doing.NOTHING
        most = 0
        fingersBefore = 0
    }

    private companion object {
        /** In milliseconds: the longest tap, and the longest wait until a finger comes back to drag. */
        const val TAP = 250L
        const val AGAIN = 300L
    }
}

/** A slow finger is exact, and a quick one gets across the whole screen. [by] is one step, of about 1/60 second. */
fun quicker(by: Offset, density: Float): Offset {
    val speed = by.getDistance() / density
    return by * (0.9f + (speed / 9f).coerceAtMost(2.1f))
}
