package bringback.app

import bringback.link.GuardAlert.What
import java.io.File
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.time.Duration.Companion.days
import org.junit.Rule
import org.junit.rules.TemporaryFolder

class AlertsTest {
    @get:Rule
    val temporary = TemporaryFolder()
    private val folder get() = temporary.root

    private var now = 1_798_400_000_000

    private fun alerts() = Alerts(File(folder, "alerts")) { now }

    @Test
    fun `keeps the newest first, also after the app was closed`() {
        val alerts = alerts()
        alerts.add("msg_first", What.TOUCHED, now / 1000 - 60, byteArrayOf(1, 2))
        alerts.add("msg_second", What.WRONG_PASSWORD, now / 1000, null)
        val later = alerts().apply { load() }.all.value
        assertEquals(listOf(What.WRONG_PASSWORD, What.TOUCHED), later.map { it.what })
        assertNull(later.first().photo)
        assertEquals(listOf<Byte>(1, 2), later.last().photo?.readBytes()?.toList())
        assertEquals(now - 60_000, later.last().at)
    }

    @Test
    fun `the same alert again is no second one`() {
        val alerts = alerts()
        repeat(2) { alerts.add("msg_same", What.UNPLUGGED, now / 1000, null) }
        assertEquals(1, alerts.all.value.size)
    }

    @Test
    fun `forgets everything after 30 days, or when the person wants it`() {
        val alerts = alerts()
        alerts.add("msg_old", What.TOUCHED, now / 1000, byteArrayOf(1))
        now += 29.days.inWholeMilliseconds
        alerts.add("msg_new", What.TOUCHED, now / 1000, byteArrayOf(1))
        assertEquals(2, alerts.all.value.size)
        now += 2.days.inWholeMilliseconds
        alerts.load()
        assertEquals(listOf("msg_new"), alerts.all.value.map { it.id })
        alerts.clear()
        assertEquals(0, File(folder, "alerts").listFiles()?.size)
    }
}
