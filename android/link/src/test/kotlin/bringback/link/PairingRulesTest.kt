package bringback.link

import java.io.File
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertIs
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

internal fun example(path: String) = File(System.getProperty("examples"), path).readText()

class PairingRulesTest {
    @Serializable
    private data class Example(
        @SerialName("mac_key") val mac: String,
        @SerialName("phone_key") val phone: String,
        val secret: String,
        val code: String
    )

    private fun key(hex: String) = assertNotNull(Fingerprint.parse(hex))

    @Test
    fun `codes match the shared examples`() {
        val examples = strictJson.decodeFromString<List<Example>>(example("pairing-codes.json"))
        assertTrue(examples.size >= 3)
        for (it in examples) assertEquals(it.code, pairingCode(key(it.mac), key(it.phone), it.secret))
    }

    @Test
    fun `shared QR code is read`() {
        val scan = assertIs<PairingOffer.Scan.Offer>(PairingOffer.read(example("valid/pair.qr.json")))
        assertTrue(scan.offer.hosts.isNotEmpty())
    }

    @Test
    fun `other codes are not taken for ours`() {
        val good = example("valid/pair.qr.json")
        val others = listOf(
            "https://example.com",
            "",
            "{}",
            "[1]",
            "null",
            """{"v":1}""",
            example("invalid/pair.qr.json"),
            good.replace("\"port\"", "\"extra\":1,\"port\""),
            good.replace(Regex("\"port\"\\s*:\\s*\\d+"), "\"port\":70000"),
            good.replace(Regex("\"hosts\"\\s*:\\s*\\[[^]]*]"), "\"hosts\":[]"),
            good.replace(Regex("\"hosts\"\\s*:\\s*\\[[^]]*]"), "\"hosts\":[\"evil.example/path?\"]")
        )
        for (text in others) assertIs<PairingOffer.Scan.SomethingElse>(PairingOffer.read(text), text)
    }

    @Test
    fun `code from a newer Mac app is recognised`() {
        val newer = example("valid/pair.qr.json").replace(Regex("\"v\"\\s*:\\s*1"), "\"v\":2")
        assertIs<PairingOffer.Scan.OtherVersion>(PairingOffer.read(newer))
    }

    @Test
    fun `answers are read as strictly as the schema says`() {
        assertNotNull(PairReply.read(example("valid/pair.reply.json")))
        assertNull(PairReply.read(example("invalid/pair.reply.json")))
        assertNull(PairReply.read("""{"v":1,"state":"refused"}"""))
        assertNull(PairReply.read("""{"v":2,"state":"paired"}"""))
        assertNull(PairReply.read("""{"v":1,"state":"paired","also":1}"""))
        assertNull(PairReply.read("paired"))
    }

    @Test
    fun `request fits the shared example`() {
        val request = strictJson.decodeFromString<PairRequest>(example("valid/pair.request.json"))
        assertEquals(1, request.v)
    }

    @Test
    fun `device names cannot hide or reorder text`() {
        assertEquals("Galaxy S24", safeDeviceName(" Galaxy\u202e S24\n"))
        assertEquals("Android phone", safeDeviceName("\u200b \t"))
        assertEquals(64, safeDeviceName("😀".repeat(80)).let { it.codePointCount(0, it.length) })
    }

    @Test
    fun `fingerprints are exactly 64 lowercase digits`() {
        val good = "0123456789abcdef".repeat(4)
        assertEquals(good, Fingerprint.parse(good).toString())
        for (bad in listOf(
            good.uppercase(),
            good.drop(1),
            "$good\n",
            "g" + good.drop(1)
        )) {
            assertNull(Fingerprint.parse(bad))
        }
    }
}
