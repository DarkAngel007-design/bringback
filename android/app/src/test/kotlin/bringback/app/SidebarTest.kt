package bringback.app

import kotlin.test.Test
import kotlin.test.assertEquals

class SidebarTest {
    private val room = 860f
    private val kept = mutableListOf<Float>()

    private fun sidebar(last: Float = Sidebar.USUAL) = Sidebar(last) { kept += it }

    private fun Sidebar.pull(by: Float, isOpen: Boolean = false) {
        hold(room, isOpen)
        drag(by, room)
        release()
    }

    @Test
    fun `it follows the finger and is kept`() {
        val sidebar = sidebar()
        sidebar.pull(40f)
        assertEquals(308f, sidebar.shown(room, false))
        assertEquals(listOf(308f), kept)
        assertEquals(308f, sidebar(kept.last()).shown(room, false))
    }

    @Test
    fun `it stops where its buttons fit`() {
        val sidebar = sidebar()
        sidebar.pull(-80f)
        assertEquals(Sidebar.LEAST, sidebar.shown(room, false))
        sidebar.pull(-100f)
        assertEquals(Sidebar.SLIM, sidebar.shown(room, false))
        sidebar.pull(-500f)
        assertEquals(Sidebar.SLIM, sidebar.shown(room, false))
    }

    @Test
    fun `the picture keeps half`() {
        val sidebar = sidebar()
        sidebar.pull(900f)
        assertEquals(room / 2, sidebar.shown(room, false))
        // Also on a smaller phone, later.
        assertEquals(300f, sidebar.shown(600f, false))
    }

    @Test
    fun `a tap goes to the strip and back to the chosen width`() {
        val sidebar = sidebar(300f)
        sidebar.shrink()
        assertEquals(Sidebar.SLIM, sidebar.shown(room, false))
        sidebar.widen()
        assertEquals(300f, sidebar.shown(room, false))
    }

    /** The list of apps does not fit into a strip. */
    @Test
    fun `the strip makes way while something is open`() {
        val sidebar = sidebar(Sidebar.SLIM)
        assertEquals(Sidebar.USUAL, sidebar.shown(room, true))
        assertEquals(Sidebar.SLIM, sidebar.shown(room, false))
        sidebar.pull(20f, isOpen = true)
        assertEquals(288f, sidebar.shown(room, true))
    }
}
