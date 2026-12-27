package bringback.link

import bringback.link.ScreenLine.Kind
import java.nio.ByteBuffer
import kotlin.concurrent.thread
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import org.junit.jupiter.api.Timeout

/** Against the real Mac code. */
@Timeout(60)
class ScreenLineTest {
    private val phone = RealMac.phone()
    private val nothing: ByteBuffer = ByteBuffer.allocate(0)

    private fun with(block: (RealMac, ScreenLine, MacAddress) -> Unit) = RealMac().use { mac ->
        mac.ask("trust ${phone.fingerprint}")
        val port = mac.ask("serve").getValue("port").toInt()
        block(mac, ScreenLine(phone, mac.key), MacAddress("127.0.0.1", port))
    }

    private fun RealMac.waitFor(what: String) {
        while (ask("screen")[what] == null) Thread.sleep(10)
    }

    @Test
    fun `the Mac gets every part of the screen`() = with { mac, line, address ->
        mac.ask("screen on")
        val wasTaken = line.hold(address) { parts ->
            parts.send(Kind.SETUP, ByteBuffer.wrap(ByteArray(30) { 1 }))
            parts.send(Kind.KEY, ByteBuffer.wrap(ByteArray(300_000) { 2 }))
            repeat(100) { parts.send(Kind.PICTURE, ByteBuffer.wrap(ByteArray(5_000) { 3 })) }
            parts.send(Kind.ALIVE, nothing)
        }
        assertTrue(wasTaken)
        val seen = mac.ask("screen")
        assertEquals(listOf("1", "1", "100", "1"), listOf("setup", "key", "picture", "alive").map { seen[it] })
    }

    @Test
    fun `a Mac that has not asked takes nothing`() = with { mac, line, address ->
        val isTaken = line.hold(address) { parts -> parts.send(Kind.KEY, ByteBuffer.wrap(byteArrayOf(1))) }
        assertFalse(isTaken)
        assertEquals(null, mac.ask("screen")["key"])
    }

    @Test
    fun `it ends when the Mac does not want it any more, and when the phone hangs up`() = with { mac, line, address ->
        // Goes on forever, so only the other side can end it.
        val forever = { parts: ScreenLine.Parts ->
            while (true) {
                parts.send(Kind.ALIVE, nothing)
                Thread.sleep(20)
            }
        }
        mac.ask("screen on")
        val first = thread { line.hold(address, forever) }
        mac.waitFor("alive")
        mac.ask("screen off")
        first.join()
        mac.ask("screen on")
        val second = thread { line.hold(address, forever) }
        mac.waitFor("alive")
        line.hangUp()
        second.join()
        mac.waitFor("ended")
    }
}
