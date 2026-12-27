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
        touch(10, Offset(0f, 20f), Offset(50f, 20f))
        touch(20, Offset(0f, 30f))
        touch(30, Offset(0f, 60f))
        touch(40)
        assertEquals(listOf("scroll 0.0 20.0"), did)
    }

    @Test
    fun `two fingers that part zoom`() {
        touch(0, Offset(0f, 0f), Offset(50f, 0f))
        touch(10, Offset(-25f, 0f), Offset(75f, 0f))
        touch(20)
        assertEquals(listOf("zoom 2.0"), did)
    }
}
