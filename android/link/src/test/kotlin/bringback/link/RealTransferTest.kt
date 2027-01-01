package bringback.link

import java.io.ByteArrayInputStream
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.net.ServerSocket
import java.net.Socket
import kotlin.concurrent.thread
import kotlin.random.Random
import kotlin.test.AfterTest
import kotlin.test.BeforeTest
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertTrue
import kotlin.time.Duration.Companion.milliseconds
import kotlinx.coroutines.runBlocking

/** Sends files to the real Mac code. */
class RealTransferTest {
    private lateinit var mac: RealMac
    private lateinit var folder: File
    private val identity = RealMac.phone()
    private var port = 0

    @BeforeTest
    fun start() {
        mac = RealMac()
        folder = kotlin.io.path.createTempDirectory("from the phone").toFile()
        open()
    }

    private fun open(free: String = "real") {
        mac.ask("trust ${identity.fingerprint}")
        mac.ask("receive $free ${folder.path}")
        port = mac.ask("serve").getValue("port").toInt()
    }

    @AfterTest
    fun stop() {
        if (::mac.isInitialized) mac.close()
        if (::folder.isInitialized) folder.deleteRecursively()
    }

    private class Memory(override val name: String, var content: ByteArray, override val mimeType: String? = null) :
        FileSource {
        override fun open(): InputStream = ByteArrayInputStream(content)
    }

    private fun sender() = FileSender(identity, mac.key, List(4) { 50.milliseconds })

    private fun visible() = folder.listFiles().orEmpty().filter { !it.isHidden }.associate { it.name to it.readBytes() }

    private suspend fun send(source: FileSource, progress: (Long) -> Unit = {}) =
        sender().send(FileSender.prepare(source), { MacAddress("127.0.0.1", port) }, progress)

    @Test
    fun `20 files of any type arrive as they are`() = runBlocking {
        val files = List(20) {
            Memory(
                "photo $it.${listOf("jpg", "zip", "kt", "xyz")[it % 4]}",
                Random.nextBytes(
                    it * 40_000
                )
            )
        }
        for (file in files) send(file)
        val arrived = visible()
        assertEquals(files.map { it.name }.toSet(), arrived.keys)
        for (file in files) assertContentEquals(file.content, arrived[file.name])
    }

    @Test
    fun `names from other apps are made safe`() = runBlocking {
        send(Memory("up/../etc\\pass\nwd", byteArrayOf(1), "Image/PNG; charset=x"))
        send(Memory("", byteArrayOf(2)))
        send(Memory("ä".repeat(400) + ".jpeg", byteArrayOf(3)))
        val names = visible().keys
        assertEquals(3, names.size)
        assertTrue(names.any { it.endsWith("pass_wd") } && names.any { it.endsWith(".jpeg") }, "$names")
    }

    @Test
    fun `progress only ever tells the truth`() = runBlocking {
        val seen = mutableListOf<Long>()
        send(Memory("a.bin", Random.nextBytes(3_000_000))) { seen += it }
        assertEquals(3_000_000, seen.last())
        assertEquals(seen.sorted(), seen)
    }

    /** Stands between phone and Mac, and hangs up after so many bytes, but only the first [times]. */
    private inner class BadWifi(private val bytes: Int, private var times: Int) : AutoCloseable {
        private val door = ServerSocket(0)
        val port get() = door.localPort
        var connections = 0

        init {
            thread(isDaemon = true) {
                while (true) {
                    val phone = try {
                        door.accept()
                    } catch (_: IOException) {
                        return@thread
                    }
                    connections++
                    val mac = Socket("127.0.0.1", this@RealTransferTest.port)
                    pass(mac, phone, Int.MAX_VALUE)
                    pass(phone, mac, bytes)
                }
            }
        }

        private fun pass(from: Socket, to: Socket, limit: Int) = thread(isDaemon = true) {
            var left = limit
            val piece = ByteArray(16_384)
            try {
                while (true) {
                    val count = from.getInputStream().read(piece)
                    if (count < 0) break
                    to.getOutputStream().write(piece, 0, count)
                    left -= count
                    if (left < 0 && times > 0) {
                        times--
                        break
                    }
                }
            } catch (_: IOException) {
                // The other direction has hung up.
            }
            from.close()
            to.close()
        }

        override fun close() = door.close()
    }

    @Test
    fun `lost connections continue where they stopped`() = runBlocking {
        val file = Memory("film.mp4", Random.nextBytes(12_000_000))
        val starts = mutableListOf<Long>()
        var last = Long.MAX_VALUE
        BadWifi(bytes = 2_000_000, times = 5).use { wifi ->
            sender().send(FileSender.prepare(file), { MacAddress("127.0.0.1", wifi.port) }) {
                // Each try begins by reporting where it starts.
                if (it < last && it < 12_000_000) starts += it
                last = it
            }
        }
        assertContentEquals(file.content, visible()["film.mp4"])
        assertTrue(starts.drop(1).all { it > 0 }, "started again from $starts")
    }

    @Test
    fun `a cancelled file leaves nothing on the Mac`() = runBlocking {
        val file = FileSender.prepare(Memory("film.mp4", Random.nextBytes(6_000_000)))
        BadWifi(bytes = 3_000_000, times = 1).use { wifi ->
            var tries = 0
            assertFailsWith<TransferException.Unreachable> {
                sender().send(file, { if (tries++ == 0) MacAddress("127.0.0.1", wifi.port) else null })
            }
        }
        val halves = File(folder, ".arriving")
        assertEquals(1, halves.listFiles()!!.size)
        assertTrue(sender().forget(file, MacAddress("127.0.0.1", port)))
        assertEquals(0, halves.listFiles()!!.size)
        // Nobody is there. That is no reason to fail.
        assertTrue(!sender().forget(file, MacAddress("127.0.0.1", 1)))
    }

    @Test
    fun `sending again after giving up continues and makes no second copy`() = runBlocking {
        val file = FileSender.prepare(Memory("film.mp4", Random.nextBytes(6_000_000)))
        var address: MacAddress? = MacAddress("127.0.0.1", port)
        BadWifi(bytes = 3_000_000, times = 1).use { wifi ->
            var tries = 0
            assertFailsWith<TransferException.Unreachable> {
                sender().send(file, { if (tries++ == 0) MacAddress("127.0.0.1", wifi.port) else null })
            }
        }
        val progress = mutableListOf<Long>()
        sender().send(file, { address }) { progress += it }
        assertTrue(progress.first() > 1_000_000, "started again from ${progress.first()}")
        sender().send(file, { address })
        assertEquals(setOf("film.mp4"), visible().keys)
    }

    @Test
    fun `file that changes while it is sent is not delivered`() = runBlocking {
        val source = Memory("notes.txt", Random.nextBytes(500_000))
        val file = FileSender.prepare(source)
        source.content = Random.nextBytes(500_000)
        assertFailsWith<TransferException.Changed> { sender().send(file, { MacAddress("127.0.0.1", port) }) }
        source.content = ByteArray(10)
        assertFailsWith<TransferException.Changed> {
            sender().send(FileSender.prepare(Memory("b", ByteArray(500))).let { PreparedFile(source, it.offer) }, {
                MacAddress("127.0.0.1", port)
            })
        }
        assertTrue(visible().isEmpty())
    }

    @Test
    fun `full disk is said in the Mac's words`() = runBlocking {
        open(free = "1000")
        val refused = assertFailsWith<TransferException.Refused> { send(Memory("big.bin", ByteArray(100_000))) }
        assertTrue(refused.message.contains("space"), refused.message)
    }

    /** An older Mac does not know "open". For this one it is a wish that it does not know either. */
    @Test
    fun `a wish that the Mac does not know still brings the file`() = runBlocking {
        val photo = object : FileSource by Memory("photo.jpg", byteArrayOf(1, 2, 3)) {
            override val shareAction = "sing"
        }
        val file = FileSender.prepare(photo)
        sender().send(file, { MacAddress("127.0.0.1", port) })
        assertTrue(file.isOnlySaved)
        assertContentEquals(byteArrayOf(1, 2, 3), visible().getValue("photo.jpg"))
    }

    @Test
    fun `a wish that the Mac knows is kept`() = runBlocking {
        val photo = object : FileSource by Memory("photo.jpg", byteArrayOf(1, 2, 3)) {
            override val shareAction = "open"
        }
        val file = FileSender.prepare(photo)
        sender().send(file, { MacAddress("127.0.0.1", port) })
        assertTrue(!file.isOnlySaved && visible().keys == setOf("photo.jpg"))
    }

    @Test
    fun `nothing is sent to a Mac with another key`() = runBlocking {
        RealMac().use { other ->
            val file = FileSender.prepare(Memory("secret.txt", ByteArray(1000)))
            assertFailsWith<TransferException.Unreachable> {
                FileSender(identity, other.key, emptyList()).send(file, { MacAddress("127.0.0.1", port) })
            }
        }
        assertTrue(visible().isEmpty())
    }

    @Test
    fun `unreadable file is a clear problem`() = runBlocking {
        val gone = object : FileSource {
            override val name = "gone.jpg"
            override val mimeType = null

            override fun open(): InputStream = throw IOException("gone")
        }
        assertFailsWith<TransferException.Unreadable> { FileSender.prepare(gone) }
        Unit
    }

    @Test
    fun `a Mac that is not there is looked for twice, and may come back in between`() = runBlocking {
        val file = FileSender.prepare(Memory("a.txt", byteArrayOf(1)))
        var searches = 0
        assertFailsWith<TransferException.Unreachable> {
            sender().send(file, {
                searches++
                null
            })
        }
        assertEquals(2, searches)
        sender().send(file, { if (searches++ == 2) null else MacAddress("127.0.0.1", port) })
        assertEquals(setOf("a.txt"), visible().keys)
    }
}
