package bringback.app

import android.app.NotificationManager
import android.os.Bundle
import android.util.Log
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.WindowManager
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.enableEdgeToEdge
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.lifecycle.lifecycleScope
import bringback.link.DisplayLine
import java.io.IOException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** This phone as one more display of the Mac, with nothing else on the screen. See decision 055. */
class DisplayActivity :
    ComponentActivity(),
    SurfaceHolder.Callback {
    private var line: DisplayLine? = null
    private var showing: Job? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        bringback.openings++
        bringback.pages++
        getSystemService(NotificationManager::class.java).cancel(ConnectionService.DISPLAY)
        enableEdgeToEdge()
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        window.attributes = window.attributes.apply {
            layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
        }
        WindowCompat.getInsetsController(window, window.decorView).run {
            systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            hide(WindowInsetsCompat.Type.systemBars())
        }
        val view = SurfaceView(this)
        view.contentDescription = getString(R.string.display_title)
        view.holder.addCallback(this)
        setContentView(view)
        lifecycleScope.launch {
            bringback.isDisplayWanted.first { !it }
            finish()
        }
    }

    override fun surfaceCreated(holder: SurfaceHolder) = Unit

    /** This comes a few times, until the phone has turned and the bars are gone. The last one counts. */
    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {
        if (line != null) return
        showing?.cancel()
        showing = lifecycleScope.launch {
            delay(400)
            val end = withContext(Dispatchers.IO) { show(holder, width, height) }
            if (end == DisplayLine.End.LOST && !isFinishing) {
                Toast.makeText(this@DisplayActivity, R.string.display_lost, Toast.LENGTH_LONG).show()
            }
            finish()
        }
    }

    private fun show(holder: SurfaceHolder, width: Int, height: Int): DisplayLine.End = try {
        val address = bringback.connection?.address
        val mac = bringback.pairedMac.load()
        if (address == null || mac == null) {
            DisplayLine.End.LOST
        } else {
            val line = DisplayLine(KeystoreIdentity.load(), mac.key)
            this.line = line
            // Android stretches it to the whole screen.
            val room = PictureRoom.of(width, height)
            MacPicture(holder.surface, room.width, room.height).use { picture ->
                val screen = DisplayLine.Screen(room.width, room.height, address.isFar)
                line.hold(address, screen, take = picture::take)
            }
        }
    } catch (error: IOException) {
        Log.w("Display", "Could not show the Mac", error)
        DisplayLine.End.LOST
    } catch (error: RuntimeException) {
        // The decoder has failed, or the surface is gone because the person has left.
        Log.w("Display", "Could not draw the Mac", error)
        DisplayLine.End.LOST
    }

    /** A display that nobody sees would only catch lost windows, so the Mac takes it away. */
    override fun onStop() {
        super.onStop()
        finish()
    }

    override fun surfaceDestroyed(holder: SurfaceHolder) {
        line?.hangUp()
    }

    override fun onDestroy() {
        bringback.pages--
        line?.hangUp()
        super.onDestroy()
    }
}
