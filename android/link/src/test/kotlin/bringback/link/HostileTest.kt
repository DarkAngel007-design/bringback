package bringback.link

import java.io.File
import java.io.IOException
import java.net.Socket
import java.util.Random
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl
import okhttp3.Request
import org.junit.jupiter.api.Timeout
import org.junit.jupiter.api.io.TempDir

/** What somebody would send who wants to break in. See decision 072. */
@Timeout(60)
class HostileTest {
    @TempDir
    lateinit var folder: File

    @Test
    fun `silent strangers do not keep the Mac out`() {
        val phone = RealMac.phone()
        val mac = RealMac.phone()
        val receiver = FileReceiver(File(folder, "notes"), FolderShelf(File(folder, "inbox"))) {}
        // They may stay for half a minute, and this test does not wait for that.
        val patience = PhoneServer.Patience(connect = 30_000)
        PhoneServer(phone, mac.fingerprint, patience, {}, receiver::answer).use { server ->
            val port = server.start("127.0.0.1")
            val strangers = List(30) { Socket("127.0.0.1", port) }
            val began = System.nanoTime()
            val url = HttpUrl.Builder().scheme("https").host("127.0.0.1").port(port).addPathSegments("v1/hello").build()
            val answer = LinkTls.client(mac, phone.fingerprint).newCall(Request.Builder().url(url).build()).execute()
            assertEquals("""{"v":1}""", answer.use { it.body.string() })
            assertTrue(System.nanoTime() - began < 10_000_000_000)
            strangers.forEach(Socket::close)
        }
    }

    @Test
    fun `closing while strangers push in is quiet`() {
        val problems = mutableListOf<Throwable>()
        val before = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { _, problem -> synchronized(problems) { problems += problem } }
        try {
            val mac = RealMac.phone().fingerprint
            val receiver = FileReceiver(File(folder, "notes"), FolderShelf(File(folder, "inbox"))) {}
            repeat(5) {
                val server = PhoneServer(RealMac.phone(), mac, PhoneServer.Patience(), {}, receiver::answer)
                val port = server.start("127.0.0.1")
                val strangers = List(20) { Socket("127.0.0.1", port) }
                server.close()
                strangers.forEach(Socket::close)
            }
            Thread.sleep(300)
        } finally {
            Thread.setDefaultUncaughtExceptionHandler(before)
        }
        assertEquals(emptyList(), problems.toList())
    }

    /** On Android, an error that nobody catches ends the whole app. */
    @Test
    fun `one bad visit does not end the app`() {
        val problems = mutableListOf<Throwable>()
        val before = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { _, problem -> synchronized(problems) { problems += problem } }
        val phone = RealMac.phone()
        val mac = RealMac.phone()
        var visits = 0
        val answer = { _: PhoneRequest -> if (visits++ == 0) error("Something odd") else PhoneReply(200, "{}") }
        try {
            PhoneServer(phone, mac.fingerprint, PhoneServer.Patience(), {}, answer).use { server ->
                val port = server.start("127.0.0.1")
                val url = HttpUrl.Builder().scheme("https").host("127.0.0.1").port(port).build()
                fun ask() = LinkTls.client(mac, phone.fingerprint).newCall(Request.Builder().url(url).build()).execute()
                assertFailsWith<IOException> { ask().close() }
                assertEquals(200, ask().use { it.code })
            }
            Thread.sleep(200)
        } finally {
            Thread.setDefaultUncaughtExceptionHandler(before)
        }
        assertEquals(emptyList(), problems.toList())
    }

    /** Whatever another app does wrong when we read its file, this one must not end. */
    @Test
    fun `a file of a broken app is only unreadable`() {
        for (problem in listOf(IllegalStateException(), IllegalArgumentException(), NullPointerException())) {
            val source = object : FileSource {
                override val name = "odd.bin"
                override val mimeType = null

                override fun open() = throw problem
            }
            assertFailsWith<TransferException.Unreadable> { runBlocking { FileSender.prepare(source) } }
        }
    }

    @Test
    fun `a file cannot be larger than the schema says`() {
        val good = example("valid/file.offer.json")
        val size = Regex(""""size_bytes":\s*\d+""")
        for (wrong in listOf("9223372036854775807", "9007199254740992", "-1")) {
            assertNull(FileOffer.read(good.replace(size, """"size_bytes":$wrong""")), wrong)
        }
        assertNotNull(FileOffer.read(good.replace(size, """"size_bytes":9007199254740991""")))
    }

    @Test
    fun `names cannot pretend`() {
        val names = mapOf(
            "photo\u202Egpj.apk" to "photogpj.apk",
            "bill.pdf\u200B.apk" to "bill.pdf.apk",
            ".nomedia" to "_.nomedia",
            "\u200B" to "file",
            "👨\u200D👩\u200D👧.jpg" to "👨\u200D👩\u200D👧.jpg",
            "résumé 名.pdf" to "résumé 名.pdf"
        )
        for ((name, shown) in names) assertEquals(shown, FileOffer.cleanName(name))
    }

    @Test
    fun `links to devices at home are copied and not opened`() {
        val near = """
            192.168.1.1/reboot 127.0.0.1:631 localhost [::1]:8080 127.1 2130706433 0x7f.0.0.1 10.0.0.1
            172.20.1.1 169.254.169.254 fritz.box router nas.local [fe80::1] [fd00::1] [::ffff:192.168.1.1]
            NAS.LOCAL. user:pw@10.1.1.1 100.64.0.1
        """.split(Regex("\\s+")).filter(String::isNotEmpty)
        for (host in near) assertFalse(SentText.linkIn("http://$host/")?.opens ?: false, host)
        val far = """
            example.com/192.168.1.1 8.8.8.8 172.32.0.1 local.example.com cafe.de [2606:4700::1111]
            10.example.com 100.128.0.1
        """.split(Regex("\\s+")).filter(String::isNotEmpty)
        for (host in far) assertTrue(SentText.linkIn("https://$host/")!!.opens, host)
    }

    @Test
    fun `any code and any answer from the network is survived`() {
        val mac = RealMac.phone().fingerprint
        for (part in listOf("{\"a\":", "[", "{\"secret\":{\"hosts\":")) {
            // A QR code holds about 4,000 letters, and anybody can print one.
            assertEquals(PairingOffer.Scan.SomethingElse, PairingOffer.read(part.repeat(4_000 / part.length)))
        }
        val random = Random(7)
        repeat(20_000) {
            val answer = ByteArray(random.nextInt(300)).also(random::nextBytes)
            // Often enough, let the counts be small and the names point somewhere.
            if (it % 2 == 0) for (place in 4 until minOf(12, answer.size) step 2) answer[place] = 0
            MacQuestion.port(answer, mac)
        }
    }
}
