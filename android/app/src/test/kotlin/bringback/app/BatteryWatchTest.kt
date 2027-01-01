package bringback.app

import android.os.BatteryManager.BATTERY_STATUS_CHARGING
import android.os.BatteryManager.BATTERY_STATUS_DISCHARGING
import android.os.BatteryManager.BATTERY_STATUS_FULL
import bringback.link.LiveMessage.Battery
import kotlin.test.Test
import kotlin.test.assertEquals

class BatteryWatchTest {
    private val said = mutableListOf<Battery>()
    private val watch = BatteryWatch(said::add)

    @Test
    fun `says nothing to a Mac that has not asked`() {
        watch.changed(50, 100, BATTERY_STATUS_DISCHARGING)
        assertEquals(emptyList(), said)
        watch.asked()
        assertEquals(listOf(Battery(50, false)), said)
        // The Mac may be an older one when the line opens again.
        watch.lineOpened()
        watch.changed(49, 100, BATTERY_STATUS_DISCHARGING)
        assertEquals(1, said.size)
    }

    @Test
    fun `says only what is new`() {
        watch.asked()
        watch.changed(50, 100, BATTERY_STATUS_DISCHARGING)
        // Android also speaks up when only the temperature is another one.
        watch.changed(50, 100, BATTERY_STATUS_DISCHARGING)
        watch.changed(50, 100, BATTERY_STATUS_CHARGING)
        watch.changed(100, 100, BATTERY_STATUS_FULL)
        assertEquals(listOf(Battery(50, false), Battery(50, true), Battery(100, true)), said)
    }

    @Test
    fun `counts in percent, whatever the phone counts in`() {
        watch.asked()
        watch.changed(130, 200, BATTERY_STATUS_DISCHARGING)
        // A phone that does not know.
        watch.changed(-1, 100, BATTERY_STATUS_DISCHARGING)
        watch.changed(5, 0, BATTERY_STATUS_DISCHARGING)
        assertEquals(listOf(Battery(65, false)), said)
    }
}
