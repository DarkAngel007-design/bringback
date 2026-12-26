package bringback.link

import java.io.File
import java.util.concurrent.TimeUnit
import kotlin.test.AfterTest
import kotlin.test.BeforeTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertIs
import kotlin.test.assertTrue
import kotlin.time.Duration.Companion.seconds
import kotlin.time.measureTime
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.tls.HeldCertificate
import org.junit.jupiter.api.Assumptions.assumeTrue

/** Pairs with the real Mac code, which runs as the program `link-check`. */
class RealMacTest {
    private lateinit var process: Process

    private fun ask(command: String): Map<String, String> {
        process.outputStream.write("$command\n".encodeToByteArray())
        process.outputStream.flush()
        return answer()
    }

    private fun answer() = strictJson.parseToJsonElement(process.inputStream.bufferedLine()).jsonObject
        .mapValues { it.value.jsonPrimitive.content }

    /** One line, without reading ahead. */
    private fun java.io.InputStream.bufferedLine(): String {
        val line = StringBuilder()
        while (true) {
            val next = read()
            if (next < 0 || next == '\n'.code) return line.toString()
            line.append(next.toChar())
        }
    }

    @BeforeTest
    fun start() {
        val program = System.getProperty("mac")
        assumeTrue(program != null, "Set BRINGBACK_LINK_CHECK to test against the real Mac code")
        process = ProcessBuilder(File(program!!).path).redirectError(ProcessBuilder.Redirect.DISCARD).start()
        answer()
    }

    @AfterTest
    fun stop() {
        if (::process.isInitialized) process.destroyForcibly().waitFor(5, TimeUnit.SECONDS)
    }

    private fun phone(): PhoneIdentity {
        val held = HeldCertificate.Builder().commonName("Test phone").ecdsa256().build()
        return PhoneIdentity(held.certificate, held.keyPair.private)
    }

    /** What the camera would read, with addresses that work on this computer. */
    private fun scan(change: (String) -> String = { it }): PairingOffer {
        val text = ask("pair 20").getValue("qr").replace(Regex("\"hosts\":\\[[^]]*]"), "\"hosts\":[\"127.0.0.1\"]")
        return assertIs<PairingOffer.Scan.Offer>(PairingOffer.read(change(text))).offer
    }

    @Test
    fun `both show the same digits and pair after the click`() = runBlocking {
        val identity = phone()
        val client = PairingClient(identity, "Galaxy S24")
        val attempt = client.start(scan())
        val seen = ask("event")
        assertEquals("compare", seen["event"])
        assertEquals("Galaxy S24", seen["name"])
        assertEquals(seen["code"], attempt.code)

        val waiting = async(Dispatchers.IO) { client.wait(attempt) }
        delay(300)
        assertTrue(waiting.isActive, "nothing may be saved before the click")
        ask("confirm")
        waiting.await()
        assertEquals(identity.fingerprint.toString(), ask("phone")["key"])
    }

    @Test
    fun `declined phone hears why`() = runBlocking {
        val client = PairingClient(phone(), "Galaxy S24")
        val attempt = client.start(scan())
        ask("event")
        ask("decline")
        val refused = assertFailsWith<PairingException.Refused> { client.wait(attempt) }
        assertTrue(refused.message.isNotBlank() && refused.nextStep.isNotBlank())
        assertEquals("", ask("phone")["key"])
    }

    @Test
    fun `second phone gets no digits`() = runBlocking {
        val offer = scan()
        PairingClient(phone(), "First").start(offer)
        assertFailsWith<PairingException.Refused> { PairingClient(phone(), "Second").start(offer) }
        Unit
    }

    @Test
    fun `secret is not sent to another device`() = runBlocking {
        val other = "0".repeat(64)
        val offer = scan { it.replace(Regex("\"key\":\"[0-9a-f]{64}\""), "\"key\":\"$other\"") }
        assertFailsWith<PairingException.WrongMac> { PairingClient(phone(), "Galaxy").start(offer) }
        assertEquals("", ask("phone")["key"])
    }

    @Test
    fun `next address is tried when the first does not answer`() = runBlocking {
        // Nothing listens on this address of the same computer.
        val offer = scan { it.replace("\"hosts\":[", "\"hosts\":[\"127.0.0.9\",") }
        assertEquals("127.0.0.1", PairingClient(phone(), "Galaxy").start(offer).host)
    }

    @Test
    fun `leaving the screen hangs up at once`() = runBlocking {
        val client = PairingClient(phone(), "Galaxy")
        val attempt = client.start(scan())
        val waiting = launch(Dispatchers.IO, CoroutineStart.UNDISPATCHED) { client.wait(attempt) }
        delay(200)
        assertTrue(measureTime { waiting.cancelAndJoin() } < 2.seconds)
        delay(300)
        assertEquals(0, attempt.client.dispatcher.runningCallsCount(), "the call must end, not only the wait")
    }

    @Test
    fun `closed Mac app is a clear problem`() = runBlocking {
        val offer = scan()
        process.destroyForcibly().waitFor()
        assertFailsWith<PairingException.Unreachable> { PairingClient(phone(), "Galaxy").start(offer) }
        Unit
    }
}
