package bringback.link

import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertTrue
import kotlinx.coroutines.runBlocking
import org.junit.jupiter.api.Timeout

/** Two saved phones and one Mac. Against the real Mac code. */
@Timeout(60)
class TurnsTest {
    /** Stays connected, and comes back whenever the Mac hangs up, as the app does. */
    private class Phone(mac: RealMac, val identity: PhoneIdentity, val address: MacAddress) {
        val news = LinkedBlockingQueue<LiveNews>()
        val line = LiveLine(identity, mac.key)
        private val holding = thread {
            try {
                while (true) {
                    runBlocking { line.hold(address, 5000, news::put) { } }
                    Thread.sleep(50)
                }
            } catch (_: InterruptedException) {
                // The end of the test hangs up like that.
            }
        }

        fun next(): LiveNews = assertNotNull(news.poll(20, TimeUnit.SECONDS), "the Mac says nothing")

        /** The Mac says it when it changes, and once more on the new line. */
        fun waitFor(isActive: Boolean) {
            do {
                val said = next()
            } while (said != LiveNews.Turn(isActive))
        }

        fun stop() {
            holding.interrupt()
            holding.join()
        }
    }

    private fun with(block: (RealMac, Phone, Phone) -> Unit) = RealMac().use { mac ->
        val identities = List(2) { RealMac.phone() }
        identities.forEach { mac.ask("trust ${it.fingerprint}") }
        val address = MacAddress("127.0.0.1", mac.ask("serve").getValue("port").toInt())
        // The one paired last is in use.
        val (first, second) = identities.map { Phone(mac, it, address) }
        try {
            second.waitFor(true)
            first.waitFor(false)
            block(mac, first, second)
        } finally {
            first.stop()
            second.stop()
        }
    }

    private fun Phone.sends(mac: RealMac, text: String) = runBlocking {
        TextSender(identity, mac.key).send(assertNotNull(SentText.of(text))) { address }
    }

    @Test
    fun `only the phone in use can do something, and a click changes which one it is`() = with { mac, first, second ->
        assertEquals("${first.identity.fingerprint}", mac.ask("waiting")["keys"])
        assertEquals(TextSender.End.THERE, second.sends(mac, "from the second"))
        assertEquals(TextSender.End.OLD_MAC, first.sends(mac, "from the first"))
        val remote = Remote(first.identity, mac.key) { first.address }
        assertFalse(runBlocking { remote.enroll(ByteArray(91)) } is RemoteState.Ready)

        mac.ask("use ${first.identity.fingerprint}")
        first.waitFor(true)
        second.waitFor(false)
        assertEquals("${second.identity.fingerprint}", mac.ask("waiting")["keys"])
        assertEquals(TextSender.End.THERE, first.sends(mac, "from the first"))
        assertEquals(TextSender.End.OLD_MAC, second.sends(mac, "from the second"))
    }

    @Test
    fun `a waiting phone can take its turn`() = with { mac, first, second ->
        // It has no say in anything else, and stays on the line all the same.
        assertTrue(first.line.say(LiveMessage.DragEnd(LiveMessage.newDragId(), true)))
        assertTrue(first.line.say(LiveMessage.Take))
        first.waitFor(true)
        second.waitFor(false)
        assertEquals("${second.identity.fingerprint}", mac.ask("waiting")["keys"])
    }

    @Test
    fun `a phone that is not saved never gets on the line`() = with { mac, first, _ ->
        val stranger = LiveLine(RealMac.phone(), mac.key)
        assertEquals(LiveLine.End.REFUSED, runBlocking { stranger.hold(first.address, 5000) { } })
    }
}
