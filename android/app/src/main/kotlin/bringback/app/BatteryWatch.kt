package bringback.app

import android.os.BatteryManager
import bringback.link.LiveMessage

/**
 * Tells the Mac how full this phone is, and again whenever that changes. Only if the Mac has asked on this line, because
 * an earlier version of it hangs up when it hears something new. Everything here runs on one thread.
 */
class BatteryWatch(private val say: (LiveMessage.Battery) -> Unit) {
    private var now: LiveMessage.Battery? = null
    private var isWanted = false

    /** Perhaps to a Mac that has another version by now. */
    fun lineOpened() {
        isWanted = false
    }

    fun asked() {
        isWanted = true
        now?.let(say)
    }

    /** What Android says about the battery, which is much more often than the Mac needs it. */
    fun changed(level: Int, scale: Int, status: Int) {
        if (level < 0 || scale <= 0) return
        val isCharging = status in setOf(BatteryManager.BATTERY_STATUS_CHARGING, BatteryManager.BATTERY_STATUS_FULL)
        val new = LiveMessage.Battery((level * 100 / scale).coerceIn(0, 100), isCharging)
        if (new == now) return
        now = new
        if (isWanted) say(new)
    }
}
