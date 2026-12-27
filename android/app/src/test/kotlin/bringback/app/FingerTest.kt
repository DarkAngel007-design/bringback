package bringback.app

import bringback.app.Finger.Point
import kotlin.test.Test
import kotlin.test.assertEquals

class FingerTest {
    private var time = 0L
    private var isTaken = true
    private val drawn = mutableListOf<Finger.Piece>()
    private val finger = Finger({ time }) {
        drawn += it
        isTaken
    }

    private fun summary() = drawn.map { "${it.from.x.toInt()}>${it.to.x.toInt()}${if (it.staysDown) "" else " up"}" }

    @Test
    fun `a click is a finger that comes and goes`() {
        finger.down(Point(5f, 5f))
        finger.up(Point(5f, 5f))
        assertEquals(listOf("5>5"), summary())
        finger.done()
        assertEquals(listOf("5>5", "5>5 up"), summary())
        assertEquals(listOf(true, false), drawn.map { it.isFirst })
    }

    @Test
    fun `what comes while Android is busy becomes one piece`() {
        finger.down(Point(0f, 0f))
        for (x in 1..9) finger.move(Point(x * 10f, 0f))
        time = 16
        finger.done()
        finger.move(Point(100f, 0f))
        finger.up(Point(120f, 0f))
        finger.done()
        assertEquals(listOf("0>0", "0>90", "90>120 up"), summary())
        assertEquals(16, drawn[1].millis)
    }

    /** Android throws the finger away for a movement that goes nowhere. */
    @Test
    fun `a movement that goes nowhere is left out`() {
        finger.down(Point(5f, 5f))
        finger.done()
        finger.move(Point(5.4f, 5f))
        finger.move(Point(30f, 5f))
        finger.done()
        finger.up(Point(30f, 5f))
        assertEquals(listOf("5>5", "5>30", "30>30 up"), summary())
    }

    @Test
    fun `two clicks in a row do not get mixed up`() {
        repeat(2) {
            finger.down(Point(5f, 5f))
            finger.up(Point(5f, 5f))
        }
        repeat(4) { finger.done() }
        assertEquals(listOf(true, false, true, false), drawn.map { it.staysDown })
    }

    @Test
    fun `a finger that Android threw away does not come back by itself`() {
        finger.down(Point(0f, 0f))
        finger.lost()
        finger.move(Point(50f, 0f))
        finger.up(Point(60f, 0f))
        assertEquals(1, drawn.size)
        finger.down(Point(7f, 0f))
        assertEquals("7>7", summary().last())
    }

    @Test
    fun `nothing hangs when Android refuses`() {
        isTaken = false
        finger.down(Point(0f, 0f))
        isTaken = true
        finger.down(Point(3f, 0f))
        assertEquals(listOf(true, true), drawn.map { it.isFirst })
    }
}
