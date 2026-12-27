package bringback.link

import bringback.link.TouchInput.Edit
import bringback.link.TouchInput.Key
import kotlin.concurrent.thread
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlinx.coroutines.runBlocking
import org.junit.jupiter.api.Timeout

@Timeout(60)
class TouchInputTest {
    private val phone = RealMac.phone()

    /** Against the real Mac code. */
    @Test
    fun `understands everything that the Mac says`() = RealMac().use { mac ->
        mac.ask("trust ${phone.fingerprint}")
        val address = MacAddress("127.0.0.1", mac.ask("serve").getValue("port").toInt())
        val heard = java.util.concurrent.LinkedBlockingQueue<LiveNews>()
        val line = LiveLine(phone, mac.key)
        val holding = thread {
            try {
                runBlocking { line.hold(address, 5000, heard::put) { } }
            } catch (_: InterruptedException) {
                // The end of this test hangs up like that.
            }
        }
        mac.ask("live")
        assertEquals<LiveNews>(LiveNews.Turn(true), heard.take())
        val all = mapOf(
            "down 0.5 0.25" to TouchInput.Down(0.5f, 0.25f),
            "move 1 0" to TouchInput.Move(1f, 0f),
            "up 0.1234 0.9" to TouchInput.Up(0.1234f, 0.9f),
            "back" to TouchInput.Back,
            "home" to TouchInput.Home,
            "recents" to TouchInput.Recents,
            "text Grüße 👋" to TouchInput.Text("Grüße 👋")
        ) + Key.entries.associate { "key ${it.name.lowercase()}" to TouchInput.Press(it) } +
            Edit.entries.associate { "edit ${it.name.lowercase()}" to TouchInput.Change(it) }
        for ((words, expected) in all) {
            mac.ask("touch $words")
            assertEquals<LiveNews>(LiveNews.Touch(expected), heard.take())
        }
        holding.interrupt()
        holding.join()
    }

    @Test
    fun `refuses what does not belong`() {
        assertEquals(LiveNews.Touch(TouchInput.Down(0.5f, 0.25f)), LiveNews.read(example("valid/touch.input.json")))
        assertNull(LiveNews.read(example("invalid/touch.input.json")))
        for (body in listOf(
            """{"do":"down","x":0.5}""",
            """{"do":"back","x":0.5}""",
            """{"do":"key","key":"power"}""",
            """{"do":"text","text":""}""",
            """{"do":"install"}"""
        )) {
            assertNull(LiveNews.read("""{"v":1,"type":"touch.input","id":"msg_12345","body":$body}"""), body)
        }
    }
}
