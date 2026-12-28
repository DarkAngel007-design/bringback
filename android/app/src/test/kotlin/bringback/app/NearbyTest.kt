package bringback.app

import java.io.IOException
import java.net.InetAddress
import java.security.KeyStoreException
import java.security.ProviderException
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class NearbyTest {
    private fun own(address: String, bits: Int) = OwnAddress(InetAddress.getByName(address), bits)

    /** Its own hotspot is no Wi-Fi for Android, and the phone once never looked for the Mac there. */
    @Test
    fun `the Mac in this phone's hotspot is near`() {
        val phone = listOf(own("127.0.0.1", 8), own("100.77.1.9", 30), own("10.158.3.1", 24))
        assertTrue(isNextTo("10.158.3.77", phone))
        assertFalse(isNextTo("10.158.4.77", phone))
        assertFalse(isNextTo("192.168.7.20", phone))
        assertFalse(isNextTo("127.0.0.1", phone))
    }

    @Test
    fun `only looks at addresses, and never at names`() {
        for (host in listOf(
            "mac.local",
            "",
            "fe80::1",
            "1.2.3"
        )) {
            assertFalse(isNextTo(host, listOf(own("1.2.3.4", 8))), host)
        }
    }

    @Test
    fun `whatever the key store throws is a problem that everybody knows`() {
        val all = listOf(KeyStoreException(), ProviderException(), NullPointerException(), IllegalStateException())
        for (problem in all) assertFailsWith<IOException> { keyStore { throw problem } }
        assertEquals(3, keyStore { 3 })
    }
}
