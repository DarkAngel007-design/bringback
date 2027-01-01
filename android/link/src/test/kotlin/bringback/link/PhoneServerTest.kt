package bringback.link

import java.io.File
import java.io.IOException
import java.net.Socket
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread
import kotlin.random.Random
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertIs
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancelChildren
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.toRequestBody
import okio.BufferedSink
import org.junit.jupiter.api.Timeout
import org.junit.jupiter.api.io.TempDir

@Timeout(60)
class PhoneServerTest {
    @TempDir
    lateinit var folder: File

    private val phone = RealMac.phone()
    private val mac = RealMac.phone()
    private val arrivals = CopyOnWriteArrayList<Arrival>()
    private val servers = mutableListOf<PhoneServer>()

    @AfterTest
    fun stop() = servers.forEach(PhoneServer::close)

    private val inbox get() = File(folder, "inbox")
    private val shelf by lazy { FolderShelf(inbox) }

    private fun receiver() = FileReceiver(File(folder, "notes"), shelf) { arrivals += it }

    private fun serve(
        receiver: FileReceiver = receiver(),
        patience: PhoneServer.Patience = PhoneServer.Patience()
    ): Int = PhoneServer(phone, mac.fingerprint, patience, {}, receiver::answer).also { servers += it }
        .start("127.0.0.1")

    private fun leaving(left: CountDownLatch) = object : PhoneServer.Events {
        override fun unpaired() = left.countDown()
    }

    private fun offer(content: ByteArray, name: String = "note.txt") = FileOffer(
        FileOffer.newId(),
        name,
        content.size.toLong(),
        java.security.MessageDigest.getInstance("SHA-256").digest(content).toHexString(),
        "text/plain"
    )

    private fun call(port: Int, request: Request.Builder.(HttpUrl.Builder) -> Unit, who: PhoneIdentity = mac): String {
        val url = HttpUrl.Builder().scheme("https").host("127.0.0.1").port(port)
        val client = LinkTls.client(who, phone.fingerprint)
        return client.newCall(Request.Builder().apply { request(url) }.build()).execute().use { it.body.string() }
    }

    private fun offered(port: Int, offer: FileOffer): FileReply? = FileReply.read(
        call(port, { url(it.addPathSegments("v1/files").build()).post(offer.message().toRequestBody(jsonType)) })
    )

    private fun uploaded(port: Int, offer: FileOffer, bytes: ByteArray, from: Long = 0): FileReply? = FileReply.read(
        call(port, {
            url(it.addPathSegments("v1/files/${offer.id}").build()).header("Upload-Offset", "$from")
                .put(bytes.toRequestBody())
        })
    )

    @Test
    fun `an alert counts only once it is saved, and anything else is refused`() {
        val good = example("valid/guard.alert.json")
        val bad = example("invalid/guard.alert.json")
        val alerts = CopyOnWriteArrayList<GuardAlert>()
        var hasRoom = false
        val events = object : PhoneServer.Events {
            override fun alert(alert: GuardAlert) = hasRoom.also { if (it) alerts += alert }
        }
        val port = PhoneServer(phone, mac.fingerprint, receiver(), events).also { servers += it }.start("127.0.0.1")
        fun send(text: String) =
            call(port, { url(it.addPathSegments("v1/guard").build()).post(text.toRequestBody(jsonType)) })
        assertEquals("{}", send(good))
        hasRoom = true
        assertEquals("""{"v":1}""", send(good))
        assertEquals("{}", send(bad))
        // Not a picture.
        assertEquals("{}", send(good.replace("/9j/2Q==", "aGVsbG8=")))
        val alert = alerts.single()
        assertEquals(GuardAlert.What.WRONG_PASSWORD to 1_798_390_000L, alert.what to alert.at)
        assertEquals(4, alert.photo?.size)
    }

    @Test
    fun `takes a file and says so`() {
        val port = serve()
        val content = Random(1).nextBytes(700_000)
        val offer = offer(content, "holiday photo é.jpg")
        assertEquals(FileReply.Send(0), offered(port, offer))
        assertEquals(FileReply.Done, uploaded(port, offer, content))
        assertContentEquals(content, File(inbox, "holiday photo é.jpg").readBytes())
        assertEquals("holiday photo é.jpg", assertIs<Arrival.Saved>(arrivals.last()).name)
        // The Mac may not have heard the answer. Nothing arrives twice.
        assertEquals(FileReply.Done, offered(port, offer))
        assertEquals(1, inbox.listFiles()!!.size)
    }

    @Test
    fun `an empty file is a file too`() {
        val port = serve()
        val offer = offer(ByteArray(0))
        assertEquals(FileReply.Send(0), offered(port, offer))
        assertEquals(FileReply.Done, uploaded(port, offer, ByteArray(0)))
        assertEquals(0, File(inbox, "note.txt").length())
    }

    @Test
    fun `continues where it stopped, also after a restart`() {
        val content = Random(2).nextBytes(500_000)
        val offer = offer(content)
        val port = serve()
        offered(port, offer)
        assertEquals(FileReply.Send(200_000), uploaded(port, offer, content.copyOf(200_000)))

        val later = serve(receiver())
        assertEquals(FileReply.Send(200_000), offered(later, offer))
        // From the wrong place, nothing is written.
        assertEquals(FileReply.Send(200_000), uploaded(later, offer, content, from = 0))
        assertEquals(FileReply.Done, uploaded(later, offer, content.copyOfRange(200_000, 500_000), from = 200_000))
        assertContentEquals(content, File(inbox, "note.txt").readBytes())
    }

    private fun forgotten(port: Int, id: String): Boolean =
        call(port, { url(it.addPathSegments("v1/files/").build().toString() + id).delete() }) == """{"v":1}"""

    @Test
    fun `a cancelled file leaves nothing behind, also after a restart`() {
        val content = Random(4).nextBytes(500_000)
        val offer = offer(content)
        val port = serve()
        offered(port, offer)
        uploaded(port, offer, content.copyOf(200_000))
        assertTrue(forgotten(port, offer.id))
        assertEquals(emptyList(), inbox.listFiles()!!.toList())
        assertEquals(offer.id, assertIs<Arrival.Stopped>(arrivals.last()).id)
        assertTrue(!forgotten(port, offer.id))

        val old = offer(content, "old.txt")
        offered(port, old)
        uploaded(port, old, content.copyOf(200_000))
        assertTrue(forgotten(serve(receiver()), old.id))
        assertEquals(emptyList(), inbox.listFiles()!!.toList())
    }

    @Test
    fun `a file can be cancelled while the old connection is still open`() {
        val content = Random(5).nextBytes(500_000)
        val offer = offer(content)
        val port = serve()
        offered(port, offer)
        val held = CountDownLatch(1)
        val pieces = object : RequestBody() {
            override fun contentType() = null

            override fun contentLength() = content.size.toLong()

            override fun writeTo(sink: BufferedSink) {
                sink.write(content, 0, 300_000).flush()
                held.await(20, TimeUnit.SECONDS)
            }
        }
        val sending = thread {
            // The phone hangs up in the middle of it.
            assertFailsWith<IOException> {
                call(port, {
                    url(it.addPathSegments("v1/files/${offer.id}").build()).header("Upload-Offset", "0").put(pieces)
                })
            }
        }
        while (arrivals.none { it is Arrival.Coming }) Thread.sleep(5)
        assertTrue(forgotten(port, offer.id))
        assertEquals(emptyList(), inbox.listFiles()!!.toList())
        assertIs<Arrival.Stopped>(arrivals.last())
        held.countDown()
        sending.join()
    }

    @Test
    fun `what has arrived cannot be taken back, and an ID is never a path`() {
        val port = serve()
        val content = ByteArray(1000) { 1 }
        val offer = offer(content)
        offered(port, offer)
        uploaded(port, offer, content)
        assertTrue(!forgotten(port, offer.id))
        assertContentEquals(content, File(inbox, "note.txt").readBytes())
        for (id in listOf("", "x", "file_%2e%2e", "file_a%2f..%2fsecret")) assertTrue(!forgotten(port, id), id)
    }

    @Test
    fun `a damaged file is not kept`() {
        val port = serve()
        val content = ByteArray(1000) { 1 }
        val offer = offer(content)
        offered(port, offer)
        assertEquals(FileReply.Send(0), uploaded(port, offer, ByteArray(1000) { 2 }))
        assertTrue(!File(inbox, "note.txt").exists())
        assertEquals(FileReply.Done, uploaded(port, offer, content))
    }

    @Test
    fun `more than was offered is refused`() {
        val port = serve()
        val offer = offer(ByteArray(10))
        offered(port, offer)
        assertIs<FileReply.Refused>(uploaded(port, offer, ByteArray(500_000)))
        assertTrue(!File(inbox, "note.txt").exists())
    }

    @Test
    fun `says when the phone is full, and goes on when there is room`() {
        val port = serve()
        val content = Random(3).nextBytes(600_000)
        val offer = offer(content)
        shelf.free = 1_000
        assertTrue("full" in assertIs<FileReply.Refused>(offered(port, offer)).message)

        shelf.free = Long.MAX_VALUE / 2
        shelf.room = 300_001
        assertEquals(FileReply.Send(0), offered(port, offer))
        uploaded(port, offer, content)
        shelf.room = Long.MAX_VALUE
        val rest = assertIs<FileReply.Send>(offered(port, offer)).offset
        assertEquals(300_001, rest)
        assertEquals(FileReply.Done, uploaded(port, offer, content.copyOfRange(rest.toInt(), content.size), rest))
        assertContentEquals(content, File(inbox, "note.txt").readBytes())
    }

    @Test
    fun `a stranger gets nothing`() {
        val port = serve()
        val stranger = RealMac.phone()
        assertFailsWith<IOException> { call(port, { url(it.addPathSegments("v1/hello").build()) }, stranger) }
        assertEquals("""{"v":1}""", call(port, { url(it.addPathSegments("v1/hello").build()) }))
        // A silent visitor is sent away, and so many of them do not lock out the Mac.
        // Long enough for the Mac on a busy computer, where 300 ms were too short once.
        val impatient = serve(patience = PhoneServer.Patience(connect = 3_000))
        val silent = List(20) { Socket("127.0.0.1", impatient) }
        silent.first().soTimeout = 15_000
        // TLS says goodbye in a few bytes, and then it is over.
        assertTrue(silent.first().getInputStream().readBytes().size < 50)
        assertEquals("""{"v":1}""", call(impatient, { url(it.addPathSegments("v1/hello").build()) }))
        silent.forEach(Socket::close)
    }

    @Test
    fun `an offer that no schema allows is refused`() {
        val good = example("valid/file.offer.json")
        assertEquals("whiteboard 1.jpg", FileOffer.read(good)?.name ?: "none")
        assertNull(FileOffer.read(example("invalid/file.offer.json")))
        for (name in listOf("..", "a/b", "a\\\\b", "", "a\\u0000b")) {
            assertNull(FileOffer.read(good.replace("whiteboard 1.jpg", name)), name)
        }
        assertNull(FileOffer.read(good.replace("file_01", "../_01")))
        assertNull(FileOffer.read("nonsense"))
    }

    @Test
    fun `says why there is no line`() = runBlocking {
        val line = LiveLine(mac, phone.fingerprint)
        // Another server of ours stands in for a Mac without an open line.
        assertEquals(LiveLine.End.OLD_MAC, line.hold(MacAddress("127.0.0.1", serve()), 1) {})
        val stranger = LiveLine(RealMac.phone(), phone.fingerprint)
        assertEquals(LiveLine.End.REFUSED, stranger.hold(MacAddress("127.0.0.1", serve()), 1) {})
        val nobody = java.net.ServerSocket(0).use { it.localPort }
        assertEquals(LiveLine.End.BLOCKED, line.hold(MacAddress("127.0.0.1", nobody), 1) {})
    }

    @Test
    fun `unpairing on the real Mac reaches this phone, and the other way round`() = RealMac().use { real ->
        real.ask("trust ${phone.fingerprint}")
        val macPort = real.ask("serve").getValue("port").toInt()
        val left = CountDownLatch(1)
        val server = PhoneServer(phone, real.key, receiver(), leaving(left)).also { servers += it }
        val port = server.start("127.0.0.1")
        runBlocking {
            val line = LiveLine(phone, real.key)
            suspend fun CoroutineScope.open(): Job {
                val isOpen = CompletableDeferred<Unit>()
                val held = launch(Dispatchers.IO) {
                    line.hold(MacAddress("127.0.0.1", macPort), port) { isOpen.complete(Unit) }
                }
                isOpen.await()
                return held
            }

            val first = open()
            assertEquals("here", real.ask("live")["event"])
            assertTrue(line.sayUnpaired())
            assertEquals("unpaired", real.ask("live")["event"])
            first.join()
            assertEquals(1, left.count)

            open()
            do {
                val event = real.ask("live")["event"]
            } while (event != "here")
            assertNull(real.ask("unpair")["error"])
            assertTrue(left.await(5, TimeUnit.SECONDS))
            coroutineContext.cancelChildren()
        }
    }

    @Test
    fun `text and links go both ways with the real Mac`() = RealMac().use { real ->
        real.ask("trust ${phone.fingerprint}")
        val macPort = real.ask("serve").getValue("port").toInt()
        val taken = LinkedBlockingQueue<SentText>()
        val events = object : PhoneServer.Events {
            override fun text(text: SentText) {
                taken += text
            }
        }
        val port = PhoneServer(phone, real.key, receiver(), events).also { servers += it }.start("127.0.0.1")
        runBlocking {
            val sender = TextSender(phone, real.key)
            val strange = "Grüße 🪃\n\"two\" lines"
            assertEquals(TextSender.End.THERE, sender.send(SentText.of(strange)!!) { MacAddress("127.0.0.1", macPort) })
            assertEquals(mapOf("text" to strange, "opens" to "no"), real.ask("text"))
            val link = SentText.linkIn("Look: https://example.com/a?b=1")!!
            assertEquals(TextSender.End.THERE, sender.send(link) { MacAddress("127.0.0.1", macPort) })
            assertEquals(mapOf("text" to "https://example.com/a?b=1", "opens" to "yes"), real.ask("text"))
            assertEquals(TextSender.End.AWAY, sender.send(link) { null })

            val held =
                launch(Dispatchers.IO) { LiveLine(phone, real.key).hold(MacAddress("127.0.0.1", macPort), port) {} }
            assertEquals("here", real.ask("live")["event"])
            assertNull(real.ask("say https://example.com/x")["error"])
            assertEquals(SentText("https://example.com/x", true), taken.poll(5, TimeUnit.SECONDS))
            assertNull(real.ask("say just some words")["error"])
            assertEquals(SentText("just some words", false), taken.poll(5, TimeUnit.SECONDS))
            held.cancel()
        }
    }

    @Test
    fun `only the message that we agreed on unpairs`() {
        val left = CountDownLatch(1)
        val server = PhoneServer(phone, mac.fingerprint, receiver(), leaving(left)).also { servers += it }
        val port = server.start("127.0.0.1")
        val good = example("valid/pair.end.json")

        fun say(text: String, who: PhoneIdentity = mac) = call(
            port,
            { url(it.addPathSegments("v1/unpair").build()).post(text.toRequestBody(jsonType)) },
            who
        )
        assertEquals("{}", say(example("invalid/pair.end.json")))
        assertEquals("{}", say("nonsense"))
        assertFailsWith<IOException> { say(good, RealMac.phone()) }
        assertEquals(1, left.count)
        assertEquals("""{"v":1}""", say(good))
        assertTrue(left.await(5, TimeUnit.SECONDS))
    }

    @Test
    fun `the real Mac sends to where the open line comes from`() {
        RealMac().use { real ->
            real.ask("trust ${phone.fingerprint}")
            val macPort = real.ask("serve").getValue("port").toInt()
            val server = PhoneServer(phone, real.key, receiver(), object : PhoneServer.Events {}).also { servers += it }
            val port = server.start("127.0.0.1")
            val line = LiveLine(phone, real.key)
            val opened = CountDownLatch(1)
            val asked = CountDownLatch(1)
            val hear = { news: LiveNews -> if (news == LiveNews.Battery) asked.countDown() }
            val holding = thread {
                try {
                    runBlocking { line.hold(MacAddress("127.0.0.1", macPort), port, hear) { opened.countDown() } }
                } catch (_: InterruptedException) {
                    // The end of this test hangs up like that.
                }
            }
            assertTrue(opened.await(10, TimeUnit.SECONDS))
            assertEquals(mapOf("event" to "here", "port" to "$port"), real.ask("live"))

            val file = File(folder, "from the mac.bin").apply { writeBytes(Random(4).nextBytes(9_000_000)) }
            assertEquals("true", real.ask("deliver ${file.path}")["ok"])
            assertContentEquals(file.readBytes(), File(inbox, "from the mac.bin").readBytes())
            assertTrue(arrivals.count { it is Arrival.Coming } in 2..101)

            // What the finger does gets there too.
            val id = LiveMessage.newDragId()
            // The Mac takes nothing but a JPEG, and knows it by its first bytes.
            val jpeg = byteArrayOf(-1, -40, -1) + ByteArray(497) { 7 }
            assertTrue(line.say(LiveMessage.DragStart(id, "a/b.jpg", 2, jpeg)))
            line.say(LiveMessage.DragMove(id, 0.25f, 1.7f))
            line.say(LiveMessage.DragEnd(id, dropped = true))
            val start = real.ask("live")
            assertEquals(
                listOf("start", "a_b.jpg", "2", "500"),
                listOf("event", "name", "count", "preview").map(start::get)
            )
            val move = real.ask("live")
            assertEquals(listOf("move", "0.25", "1"), listOf("event", "across", "out").map(move::get))
            assertEquals("true", real.ask("live")["dropped"])

            // How full this phone is, once the Mac wants to know.
            assertEquals("true", real.ask("battery")["ok"])
            assertTrue(asked.await(10, TimeUnit.SECONDS))
            line.say(LiveMessage.Battery(64, isCharging = true))
            assertEquals(mapOf("event" to "battery", "level" to "64", "charging" to "true"), real.ask("live"))

            // Unpaired on the Mac: the line ends, and it does not open again.
            holding.interrupt()
            assertEquals("gone", real.ask("live")["event"])
            holding.join()
            assertTrue(!line.say(LiveMessage.DragEnd(id, dropped = false)))
        }
    }
}
