package bringback.link

import java.net.Inet4Address
import java.net.NetworkInterface
import java.nio.ByteBuffer
import kotlin.random.Random
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import org.junit.jupiter.api.Assumptions.assumeTrue

class MacQuestionTest {
    private val mac = Fingerprint.parse("0123456789abcdef" + "0".repeat(48))!!

    /** Shaped like the real answer of a Mac: a phone and a Mac are there, and names point back. */
    private fun answer(): ByteArray = ByteBuffer.allocate(512).run {
        fun part(text: String) = put(text.length.toByte()).put(text.encodeToByteArray())

        fun record(name: Int, type: Int, data: ByteArray) {
            putShort((0xC000 or name).toShort()).putShort(type.toShort()).putShort(1).putInt(10)
            putShort(data.size.toShort()).put(data)
        }

        fun service(port: Int) = ByteBuffer.allocate(7).putInt(0).putShort(port.toShort()).put(0).array()

        fun text(value: String) = byteArrayOf(value.length.toByte()) + value.encodeToByteArray()
        putShort(1).putShort(0x8400.toShort()).putShort(1).putShort(2).putShort(0).putShort(4)
        part("_bringback")
        part("_tcp")
        part("local")
        put(0).putShort(12).putShort(1)
        val names = listOf("phone-fedcba", "mac-012345").map { name ->
            putShort(0xC00C.toShort()).putShort(12).putShort(1).putInt(10).putShort((name.length + 3).toShort())
            position().also {
                part(name)
                putShort(0xC00C.toShort())
            }
        }
        record(names[0], 33, service(50_265))
        record(names[0], 16, text("id=fedcba9876543210"))
        record(names[1], 33, service(54_020))
        record(names[1], 16, text("id=0123456789abcdef"))
        array().copyOf(position())
    }

    @Test
    fun `the port of the right Mac is found`() {
        assertEquals(54_020, MacQuestion.port(answer(), mac))
        assertNull(MacQuestion.port(answer(), Fingerprint.parse("ab".repeat(32))!!))
    }

    @Test
    fun `broken answers do no harm`() {
        val good = answer()
        val random = Random(1)
        for (length in good.indices) assertNull(MacQuestion.port(good.copyOf(length), mac))
        repeat(20_000) {
            val bad = good.copyOf()
            repeat(3) { bad[random.nextInt(bad.size)] = random.nextInt().toByte() }
            MacQuestion.port(bad, mac)
        }
        // A name that points at itself.
        MacQuestion.port(
            good.copyOf().also {
                it[29] = 0xC0.toByte()
                it[30] = 29
            },
            mac
        )
    }

    @Test
    fun `a real Mac answers when it is asked directly`() = runBlocking {
        RealMac().use { real ->
            val here = NetworkInterface.getNetworkInterfaces().asSequence()
                .filter { it.isUp && !it.isLoopback && !it.isPointToPoint }
                .flatMap { it.inetAddresses.asSequence() }.firstOrNull { it is Inet4Address }?.hostAddress
            assumeTrue(here != null, "This computer has no network")
            real.ask("announce 45678")
            var found: MacAddress? = null
            // Announcing takes a moment.
            for (i in 1..20) {
                found = MacQuestion.ask(here!!, real.key)
                if (found != null) break
                delay(250)
            }
            assertEquals(MacAddress(here!!, 45_678), assertNotNull(found))
            assertNull(MacQuestion.ask(here, mac))
        }
    }
}
