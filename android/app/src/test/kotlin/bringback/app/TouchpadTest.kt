package bringback.app

import androidx.compose.ui.geometry.Offset
import kotlin.test.Test
import kotlin.test.assertEquals

class TouchpadTest {
    private val did = mutableListOf<String>()
    private val touchpad = Touchpad(
        slop = 10f,
        object : Touchpad.Pad {
            override fun move(by: Offset) = say("move ${by.x} ${by.y}")

            override fun scroll(by: Offset) = say("scroll ${by.x} ${by.y}")

            override fun fling(speed: Offset) = say("fling ${speed.x.toInt()} ${speed.y.toInt()}")

            override fun swipe(way: Touchpad.Way) = say("swipe $way")

            override fun pinch(isClosing: Boolean) = say(if (isClosing) "together" else "apart")

            override fun zoom(factor: Float) = say("zoom $factor")

            override fun click() = say("click")

            override fun rightClick() = say("right")

            override fun press() = say("press")

            override fun release() = say("release")
        }
    )

    private fun say(what: String) {
        did += what
    }

    private fun touch(time: Long, first: Offset? = null, second: Offset? = null) =
        touchpad.touch(listOfNotNull(first, second), time)

    /** So many fingers in a row, moved [by] and [apart] from each other. */
    private fun hand(time: Long, fingers: Int, by: Offset = Offset.Zero, apart: Float = 100f) =
        touchpad.touch(List(fingers) { Offset(it * apart - (fingers - 1) * apart / 2, 0f) + by }, time)

    @Test
    fun `a tap clicks, and a tap with two fingers clicks right`() {
        touch(0, Offset(5f, 5f))
        touch(40, Offset(8f, 5f))
        touch(100)
        touch(1000, Offset(5f, 5f))
        touch(1010, Offset(5f, 5f), Offset(90f, 5f))
        touch(1080, Offset(5f, 5f))
        touch(1090)
        assertEquals(listOf("click", "right"), did)
    }

    @Test
    fun `resting on it does nothing`() {
        touch(0, Offset(5f, 5f))
        touch(900)
        assertEquals(emptyList(), did)
    }

    @Test
    fun `a finger moves the pointer after a short way`() {
        touch(0, Offset(0f, 0f))
        touch(10, Offset(6f, 0f))
        touch(20, Offset(16f, 0f))
        touch(30, Offset(16f, 7f))
        touch(40)
        assertEquals(listOf("move 10.0 0.0", "move 0.0 7.0"), did)
    }

    @Test
    fun `a tap and then holding on drags`() {
        touch(0, Offset(0f, 0f))
        touch(50)
        touch(200, Offset(0f, 0f))
        touch(220, Offset(20f, 0f))
        touch(240, Offset(25f, 0f))
        touch(260)
        assertEquals(listOf("click", "press", "move 20.0 0.0", "move 5.0 0.0", "release"), did)
    }

    @Test
    fun `two fingers scroll, and the one that stays does not move the pointer`() {
        touch(0, Offset(0f, 0f), Offset(50f, 0f))
        touch(50, Offset(0f, 20f), Offset(50f, 20f))
        touch(60, Offset(0f, 30f))
        touch(70, Offset(0f, 60f))
        touch(200)
        assertEquals(listOf("scroll 0.0 20.0"), did)
    }

    /** As real fingers do it. The first one has already moved the pointer a little. */
    @Test
    fun `a second finger that comes later still scrolls`() {
        touch(0, Offset(0f, 0f))
        touch(20, Offset(0f, 15f))
        touch(30, Offset(0f, 15f), Offset(50f, 15f))
        touch(80, Offset(0f, 45f), Offset(50f, 45f))
        touch(90, Offset(0f, 55f), Offset(50f, 55f))
        touch(300)
        assertEquals(listOf("move 0.0 15.0", "scroll 0.0 30.0", "scroll 0.0 10.0"), did)
    }

    @Test
    fun `scrolling goes on when the fingers leave in full motion`() {
        hand(0, 2)
        for (step in 1..6) hand(40L + step * 10, 2, Offset(0f, step * 20f))
        touch(105)
        assertEquals("fling", did.last().substringBefore(' '))
        assertEquals(true, did.last().substringAfterLast(' ').toInt() > 1500)
    }

    @Test
    fun `two fingers that part zoom`() {
        touch(0, Offset(0f, 0f), Offset(50f, 0f))
        touch(50, Offset(-25f, 0f), Offset(75f, 0f))
        touch(200)
        assertEquals(listOf("zoom 2.0"), did)
    }

    @Test
    fun `three and four fingers swipe once, also if they land one after the other`() {
        for (fingers in 3..4) {
            val start = fingers * 1000L
            for (landed in 1..fingers) hand(start + landed * 12, landed)
            for (step in 1..10) hand(start + 100 + step * 10, fingers, Offset(-step * 10f, step * 2f))
            hand(start + 210, 1)
            touch(start + 220)
        }
        assertEquals(listOf("swipe LEFT", "swipe LEFT"), did)
    }

    @Test
    fun `three fingers know up from down`() {
        hand(0, 3)
        hand(50, 3, Offset(0f, -60f))
        touch(100)
        hand(1000, 3)
        hand(1050, 3, Offset(0f, 60f))
        touch(1100)
        assertEquals(listOf("swipe UP", "swipe DOWN"), did)
    }

    @Test
    fun `four fingers come together and part`() {
        hand(0, 4, apart = 100f)
        hand(50, 4, apart = 60f)
        touch(100)
        hand(1000, 4, apart = 60f)
        hand(1050, 4, apart = 100f)
        touch(1100)
        assertEquals(listOf("together", "apart"), did)
    }

    @Test
    fun `resting many fingers does nothing`() {
        hand(0, 4)
        touch(100)
        assertEquals(emptyList(), did)
    }
}
