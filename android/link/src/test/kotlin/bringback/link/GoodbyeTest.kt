package bringback.link

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlinx.coroutines.runBlocking
import org.junit.jupiter.api.Timeout

/** Against the real Mac code. */
@Timeout(60)
class GoodbyeTest {
    private val phone = RealMac.phone()

    @Test
    fun `the Mac hears it without an open line`() = RealMac().use { mac ->
        mac.ask("trust ${phone.fingerprint}")
        val address = MacAddress("127.0.0.1", mac.ask("serve").getValue("port").toInt())
        assertTrue(runBlocking { Goodbye(phone, mac.key).say(address) })
        assertEquals("unpaired", mac.ask("live")["event"])
    }

    @Test
    fun `nobody there, or somebody else, does not count`() = RealMac().use { mac ->
        mac.ask("trust ${phone.fingerprint}")
        val address = MacAddress("127.0.0.1", mac.ask("serve").getValue("port").toInt())
        runBlocking {
            assertFalse(Goodbye(phone, RealMac.phone().fingerprint).say(address))
            assertFalse(Goodbye(phone, mac.key).say(MacAddress("127.0.0.1", 1)))
        }
    }
}
