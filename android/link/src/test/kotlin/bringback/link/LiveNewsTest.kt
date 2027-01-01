package bringback.link

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class LiveNewsTest {
    @Test
    fun `reads what the Mac says, as in the shared examples`() {
        assertEquals(LiveNews.Anywhere("3f".repeat(32)), LiveNews.read(example("valid/anywhere.reply.json")))
        assertEquals(LiveNews.Job(JobState.RUNNING), LiveNews.read(example("valid/job.status.json")))
        assertEquals(LiveNews.Screen(true), LiveNews.read(example("valid/screen.ask.json")))
        assertNull(LiveNews.read(example("invalid/screen.ask.json")))
        assertEquals(LiveNews.Display(true), LiveNews.read(example("valid/display.ask.json")))
        assertNull(LiveNews.read(example("invalid/display.ask.json")))
        assertEquals(LiveNews.Control(true, true), LiveNews.read(example("valid/control.state.json")))
        assertNull(LiveNews.read(example("invalid/control.state.json")))
        assertEquals(LiveNews.Turn(false), LiveNews.read(example("valid/phone.turn.json")))
        assertNull(LiveNews.read(example("invalid/phone.turn.json")))
        assertEquals(LiveNews.Battery, LiveNews.read(example("valid/battery.ask.json")))
        assertNull(LiveNews.read(example("invalid/battery.ask.json")))
        assertEquals(LiveNews.Unpaired, LiveNews.read(example("valid/pair.end.json")))
        assertNull(LiveNews.read(example("invalid/pair.end.json")))
        assertNull(LiveNews.read(example("invalid/anywhere.reply.json")))
        assertNull(LiveNews.read("""{"v":1,"type":"something.new","id":"msg_1","body":{}}"""))
        assertNull(LiveNews.read("nonsense"))
    }

    @Test
    fun `off means that the phone forgets it`() {
        val off = """{"v":1,"type":"anywhere.reply","id":"msg_1","body":{"state":"off"}}"""
        assertEquals(LiveNews.Anywhere(null), LiveNews.read(off))
    }
}
