package bringback.app

import java.io.File
import java.time.LocalDate
import java.time.ZoneId
import kotlin.io.path.createTempDirectory
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class HistoryTest {
    private val folder = createTempDirectory().toFile()
    private val file = File(folder, "history")

    @AfterTest
    fun remove() {
        folder.deleteRecursively()
    }

    private fun past(id: Int, name: String = "a.jpg") = Past("id-$id", Past.Way.SENT, name, id * 1000L)

    private fun afterRestart() = History(file).apply { load() }.all.value

    @Test
    fun `it is still there after a restart, the newest first`() {
        val strange = "Tafel\t1\n, 100% größer 🪃.jpg"
        val received = Past("file_2", Past.Way.RECEIVED, strange, 5, "image/jpeg", "content://media/external/2")
        History(file).run {
            add(past(1), byteArrayOf(1, 2))
            add(received)
            // The same file is never in it twice.
            add(received)
        }
        assertEquals(listOf(received, past(1)), afterRestart())
        assertTrue(History(file).pictureOf(past(1)).exists())
    }

    @Test
    fun `a damaged line harms no other`() {
        History(file).add(past(1))
        File(file, "list").appendText("half a li\nSENT\tnot a time\t\t\t\t\n%zz\n")
        History(file).add(past(2))
        assertEquals(listOf(past(2), past(1)), afterRestart())
    }

    @Test
    fun `it does not grow for ever`() {
        val history = History(file)
        repeat(History.MOST + 1) { history.add(past(it), byteArrayOf(1)) }
        assertEquals(History.KEPT, history.all.value.size)
        assertEquals(history.all.value, afterRestart())
        assertEquals(past(History.MOST), afterRestart().first())
        assertEquals(History.KEPT, file.listFiles { it -> it.extension == "jpg" }!!.size)
    }

    @Test
    fun `clearing leaves nothing behind`() {
        val history = History(file)
        history.add(past(1), byteArrayOf(1))
        history.clear()
        assertFalse(file.exists())
        assertEquals(emptyList(), afterRestart())
        history.add(past(2))
        assertEquals(listOf(past(2)), afterRestart())
    }

    @Test
    fun `days begin at midnight where the person is`() {
        val zone = ZoneId.of("Asia/Kolkata")
        val midnight = LocalDate.of(2026, 12, 26).atStartOfDay(zone).toInstant().toEpochMilli()
        val late = past(1).copy(at = midnight - 1)
        val early = past(2).copy(at = midnight)
        val days = listOf(early, late).byDay(zone)
        assertEquals(listOf(LocalDate.of(2026, 12, 26), LocalDate.of(2026, 12, 25)), days.keys.toList())
        assertEquals(listOf(late), days[LocalDate.of(2026, 12, 25)])
    }
}
