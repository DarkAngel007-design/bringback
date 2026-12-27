package bringback.app

import androidx.compose.ui.geometry.Offset
import kotlin.math.abs

/**
 * Turns fingers into what a trackpad does. It knows nothing of screens or networks.
 *
 * One finger moves, and a tap clicks. A tap and then holding on drags. Two fingers scroll or zoom, and a tap
 * with two is a right click. Three or four swipe, and four can also come together or part.
 */
class Touchpad(private val slop: Float, private val pad: Pad) {
    enum class Way { LEFT, RIGHT, UP, DOWN }

    /** All distances are in pixels of this phone. */
    interface Pad {
        fun move(by: Offset)

        fun scroll(by: Offset)

        /** The fingers have let go while they scrolled, this fast in pixels per second. */
        fun fling(speed: Offset)

        /** [factor] above 1 makes it larger. */
        fun zoom(factor: Float)

        fun click()

        fun rightClick()

        fun press()

        fun release()

        /** Three or four fingers went this way. It comes once for each time that they are put down. */
        fun swipe(way: Way)

        /** Four fingers or more came together, or parted. Also once. */
        fun pinch(isClosing: Boolean)
    }

    private enum class Doing { NOTHING, MOVING, DRAGGING, SCROLLING, ZOOMING, DONE }

    private var doing = Doing.NOTHING

    /** How many fingers are down, and how many it was at most since the first one. */
    private var count = 0
    private var most = 0
    private var began = 0L
    private var changed = 0L
    private var ended = Long.MIN_VALUE / 2
    private var wasTap = false
    private var hasMoved = false

    private var middle = Offset.Zero
    private var spread = 0f
    private var last = 0L
    private var way = Offset.Zero
    private var stretch = 0f
    private var speed = Offset.Zero

    /** Call with every finger that is down, whenever something has changed. Empty when the last one is gone. */
    fun touch(fingers: List<Offset>, time: Long) {
        if (fingers.isEmpty()) return lift(time)
        val nowMiddle = fingers.reduce(Offset::plus) / fingers.size.toFloat()
        val nowSpread = 2 * fingers.map { (it - nowMiddle).getDistance() }.average().toFloat()
        if (most == 0) began = time
        if (fingers.size != count) {
            // Another finger came or went, so the middle jumps. That is no movement.
            if (fingers.size > most) join(fingers.size)
            count = fingers.size
            changed = time
        } else if (count == most) {
            go(nowMiddle - middle, nowSpread, time)
        }
        middle = nowMiddle
        spread = nowSpread
        last = time
    }

    /** Fingers never land at the same moment. Each one more starts the decision again. */
    private fun join(now: Int) {
        most = now
        if (doing == Doing.DRAGGING) return
        doing = Doing.NOTHING
        way = Offset.Zero
        stretch = 0f
        speed = Offset.Zero
    }

    private fun go(by: Offset, nowSpread: Float, time: Long) {
        way += by
        stretch += nowSpread - spread
        if (doing == Doing.NOTHING) doing = begin(time) ?: return
        hasMoved = true
        when (doing) {
            Doing.MOVING, Doing.DRAGGING -> pad.move(by)
            Doing.SCROLLING -> {
                val step = by * (1000f / (time - last).coerceAtLeast(1))
                speed = speed * 0.4f + step * 0.6f
                pad.scroll(by)
            }
            Doing.ZOOMING -> if (spread > 0f) pad.zoom(nowSpread / spread)
            Doing.DONE, Doing.NOTHING -> Unit
        }
    }

    /** Null as long as it may still become a tap, or as one more finger may be on its way. */
    private fun begin(time: Long): Doing? {
        val far = way.getDistance()
        val isWide = abs(stretch) > far
        return when {
            most == 1 && far > slop && wasTap && began - ended < AGAIN -> Doing.DRAGGING.also { pad.press() }
            most == 1 && far > slop -> Doing.MOVING
            most == 1 || time - changed < SETTLE -> null
            most == 2 && isWide && abs(stretch) > slop -> Doing.ZOOMING
            most == 2 && far > slop -> Doing.SCROLLING
            most == 2 -> null
            most >= 4 && isWide && abs(stretch) > slop * SWIPE -> Doing.DONE.also { pad.pinch(stretch < 0) }
            far > slop * SWIPE -> Doing.DONE.also { pad.swipe(direction()) }
            else -> null
        }
    }

    private fun direction() = when {
        abs(way.x) > abs(way.y) -> if (way.x > 0) Way.RIGHT else Way.LEFT
        else -> if (way.y > 0) Way.DOWN else Way.UP
    }

    private fun lift(time: Long) {
        if (most == 0) return
        val isTap = !hasMoved && time - began <= if (most == 1) TAP else WIDE_TAP
        when {
            doing == Doing.DRAGGING -> pad.release()
            // Fingers that rest before they leave do not want it to go on.
            doing == Doing.SCROLLING && time - last < REST -> pad.fling(speed)
            isTap && most == 1 -> pad.click()
            isTap && most == 2 -> pad.rightClick()
        }
        wasTap = isTap && most == 1
        ended = time
        doing = Doing.NOTHING
        count = 0
        most = 0
        hasMoved = false
        way = Offset.Zero
        stretch = 0f
        speed = Offset.Zero
    }

    private companion object {
        /** In milliseconds. Two fingers take longer to leave than one. */
        const val TAP = 250L
        const val WIDE_TAP = 350L

        /** The longest wait until a finger comes back to drag. */
        const val AGAIN = 300L

        /** So long after a finger landed, another one may follow. */
        const val SETTLE = 40L
        const val REST = 60L

        /** A swipe has to be this many times longer than what still counts as a tap. */
        const val SWIPE = 4
    }
}

/** A slow finger is exact, and a quick one gets across the whole screen. [by] is one step, of about 1/60 second. */
fun quicker(by: Offset, density: Float): Offset {
    val speed = by.getDistance() / density
    return by * (0.9f + (speed / 9f).coerceAtMost(2.1f))
}
