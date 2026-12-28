package bringback.link

import bringback.link.ScreenLine.Kind
import java.util.concurrent.CountDownLatch
import kotlin.concurrent.thread
import kotlin.test.Test
import kotlin.test.assertEquals
import org.junit.jupiter.api.Timeout

/** Against the real Mac code. */
@Timeout(60)
class DisplayLineTest {
    private val phone = RealMac.phone()
    private val screen = DisplayLine.Screen(2340, 1080, isLow = true)

    private fun with(block: (RealMac, DisplayLine, MacAddress) -> Unit) = RealMac().use { mac ->
        mac.ask("trust ${phone.fingerprint}")
        val port = mac.ask("serve").getValue("port").toInt()
        block(mac, DisplayLine(phone, mac.key), MacAddress("127.0.0.1", port))
    }

    @Test
    fun `shows what the Mac sends until the Mac ends it`() = with { mac, line, address ->
        mac.ask("display fake")
        val parts = mutableListOf<Pair<Kind, Int>>()
        val shown = CountDownLatch(4)
        var end: DisplayLine.End? = null
        val holding = thread {
            end = line.hold(address, screen) { kind, content ->
                parts += kind to content.size
                shown.countDown()
            }
        }
        shown.await()
        assertEquals(
            mapOf("width" to "2340", "height" to "1080", "low" to "1", "number" to "0", "hides" to "0"),
            mac.ask("display") - "closed"
        )
        mac.ask("display off")
        holding.join()
        assertEquals(listOf(Kind.SETUP to 3, Kind.KEY to 200_000, Kind.ALIVE to 0), parts.take(3))
        assertEquals(DisplayLine.End.OVER, end)
    }

    @Test
    fun `the Mac takes the display away when the phone hangs up`() = with { mac, line, address ->
        mac.ask("display fake")
        val end = line.hold(address, screen) { kind, _ -> if (kind == Kind.ALIVE) line.hangUp() }
        assertEquals(DisplayLine.End.LOST, end)
        while (mac.ask("display")["closed"] != "1") Thread.sleep(20)
    }

    @Test
    fun `without a wish from the Mac there is no display`() = with { _, line, address ->
        var parts = 0
        assertEquals(DisplayLine.End.OVER, line.hold(address, screen) { _, _ -> parts++ })
        assertEquals(0, parts)
    }
}
