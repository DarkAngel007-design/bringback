package bringback.app

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.GestureDescription
import android.accessibilityservice.GestureDescription.StrokeDescription
import android.app.KeyguardManager
import android.content.Intent
import android.graphics.Path
import android.os.Build
import android.os.SystemClock
import android.view.KeyEvent
import android.view.WindowManager
import android.view.accessibility.AccessibilityEvent
import androidx.annotation.RequiresApi
import bringback.link.TouchInput

/**
 * Lets the Mac's mouse and keyboard work on this phone. The person turns it on in the settings of Android, and
 * even then it does nothing unless the phone shows its screen on the Mac. See decision 057.
 *
 * It cannot read what is on the screen, because its settings do not ask Android for that.
 */
class TouchService : AccessibilityService() {
    private var stroke: StrokeDescription? = null
    private val finger = Finger(SystemClock::uptimeMillis, ::draw)
    private val done = object : GestureResultCallback() {
        override fun onCompleted(gesture: GestureDescription?) = finger.done()

        override fun onCancelled(gesture: GestureDescription?) {
            stroke = null
            finger.lost()
        }
    }

    override fun onServiceConnected() {
        now = this
    }

    override fun onUnbind(intent: Intent?): Boolean {
        now = null
        return super.onUnbind(intent)
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) = Unit

    override fun onInterrupt() = Unit

    private fun take(input: TouchInput) {
        // Nobody unlocks this phone from the Mac.
        if (getSystemService(KeyguardManager::class.java).isDeviceLocked) return
        when (input) {
            is TouchInput.Down -> finger.down(point(input.across, input.down))
            is TouchInput.Move -> finger.move(point(input.across, input.down))
            is TouchInput.Up -> finger.up(point(input.across, input.down))
            TouchInput.Back -> performGlobalAction(GLOBAL_ACTION_BACK)
            TouchInput.Home -> performGlobalAction(GLOBAL_ACTION_HOME)
            TouchInput.Recents -> performGlobalAction(GLOBAL_ACTION_RECENTS)
            // Older versions of Android let nobody type without reading the screen, so there it is left out.
            else -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) type(input)
        }
    }

    private fun point(across: Float, down: Float): Finger.Point {
        val screen = getSystemService(WindowManager::class.java).maximumWindowMetrics.bounds
        return Finger.Point(across * (screen.width() - 1), down * (screen.height() - 1))
    }

    private fun draw(piece: Finger.Piece): Boolean {
        val path = Path().apply {
            moveTo(piece.from.x, piece.from.y)
            if (piece.to != piece.from) lineTo(piece.to.x, piece.to.y)
        }
        val before = stroke
        val next = when {
            piece.isFirst -> StrokeDescription(path, 0, piece.millis, piece.staysDown)
            before != null -> before.continueStroke(path, 0, piece.millis, piece.staysDown)
            else -> return false
        }
        stroke = next.takeIf { piece.staysDown }
        return dispatchGesture(GestureDescription.Builder().addStroke(next).build(), done, null)
    }

    @RequiresApi(Build.VERSION_CODES.TIRAMISU)
    private fun type(input: TouchInput) {
        // Null while no text field is active.
        val field = inputMethod?.currentInputConnection ?: return
        when (input) {
            is TouchInput.Text -> field.commitText(input.text, 1, null)
            is TouchInput.Change -> field.performContextMenuAction(
                when (input.edit) {
                    TouchInput.Edit.COPY -> android.R.id.copy
                    TouchInput.Edit.PASTE -> android.R.id.paste
                    TouchInput.Edit.CUT -> android.R.id.cut
                    TouchInput.Edit.SELECT_ALL -> android.R.id.selectAll
                }
            )
            is TouchInput.Press -> for (action in listOf(KeyEvent.ACTION_DOWN, KeyEvent.ACTION_UP)) {
                field.sendKeyEvent(KeyEvent(action, input.key.code()))
            }
            else -> Unit
        }
    }

    private fun TouchInput.Key.code() = when (this) {
        TouchInput.Key.RETURN -> KeyEvent.KEYCODE_ENTER
        TouchInput.Key.DELETE -> KeyEvent.KEYCODE_DEL
        TouchInput.Key.LEFT -> KeyEvent.KEYCODE_DPAD_LEFT
        TouchInput.Key.RIGHT -> KeyEvent.KEYCODE_DPAD_RIGHT
        TouchInput.Key.UP -> KeyEvent.KEYCODE_DPAD_UP
        TouchInput.Key.DOWN -> KeyEvent.KEYCODE_DPAD_DOWN
        TouchInput.Key.TAB -> KeyEvent.KEYCODE_TAB
    }

    companion object {
        /** Null while the person has not turned it on. */
        private var now: TouchService? = null

        val isOn: Boolean get() = now != null

        /** Call on the main thread, and only while this phone shows its screen on the Mac. */
        fun take(input: TouchInput) {
            now?.take(input)
        }
    }
}
