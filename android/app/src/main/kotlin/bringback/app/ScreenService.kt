package bringback.app

import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.hardware.display.DisplayManager
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.util.Log
import android.util.Size
import android.view.Display
import android.view.Surface
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import androidx.core.content.IntentCompat
import bringback.link.ScreenLine
import java.io.IOException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Sends this phone's screen to the Mac, after the person has said yes to Android. See decision 054. */
class ScreenService : Service() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val main = Handler(Looper.getMainLooper())
    private var projection: MediaProjection? = null
    private var capture: ScreenCapture? = null
    private var line: ScreenLine? = null

    private val ended = object : MediaProjection.Callback() {
        /** From Android's own button, or because the phone was locked. */
        override fun onStop() = stopSelf()

        override fun onCapturedContentResize(width: Int, height: Int) {
            if (width > 0 && height > 0) capture?.screen = Size(width, height)
        }
    }

    /** Android 13 and older do not say how large the shared content is, so look at the screen itself. */
    private val turned = object : DisplayManager.DisplayListener {
        override fun onDisplayAdded(id: Int) = Unit

        override fun onDisplayRemoved(id: Int) = Unit

        override fun onDisplayChanged(id: Int) {
            if (id == Display.DEFAULT_DISPLAY) capture?.screen = screen()
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val yes = intent?.let { IntentCompat.getParcelableExtra(it, YES, Intent::class.java) }
        if (yes == null || projection != null) {
            // The stop button, or a second yes while the first one still counts.
            if (yes == null) stopSelf()
            return START_NOT_STICKY
        }
        ServiceCompat.startForeground(
            this,
            NOTIFICATION,
            notification(),
            ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION
        )
        val projection = getSystemService(MediaProjectionManager::class.java)
            .getMediaProjection(Activity.RESULT_OK, yes) ?: return START_NOT_STICKY.also { stopSelf() }
        this.projection = projection
        projection.registerCallback(ended, main)
        scope.launch {
            share(projection)
            stopSelf()
        }
        return START_NOT_STICKY
    }

    private suspend fun share(projection: MediaProjection) = withContext(Dispatchers.IO) {
        try {
            val address = bringback.connection?.address
            val identity = KeystoreIdentity.load()
            val mac = bringback.pairedMac.load()
            if (address == null || mac == null) return@withContext
            val quality = if (address.isFar) ScreenQuality.far else ScreenQuality.near
            val capture = ScreenCapture(projection, screen(), resources.configuration.densityDpi, quality)
            this@ScreenService.capture = capture
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                getSystemService(DisplayManager::class.java).registerDisplayListener(turned, main)
            }
            val line = ScreenLine(identity, mac.key)
            this@ScreenService.line = line
            bringback.isScreenShown = true
            line.hold(address, capture::run)
        } catch (error: IOException) {
            Log.w(TAG, "Could not share the screen", error)
        } catch (error: IllegalStateException) {
            // Also what the encoder throws when it fails.
            Log.w(TAG, "The screen cannot be recorded", error)
        }
    }

    private fun screen(): Size {
        val display = getSystemService(DisplayManager::class.java).getDisplay(Display.DEFAULT_DISPLAY)
        val (width, height) = display.mode.physicalWidth to display.mode.physicalHeight
        val isTurned = display.rotation == Surface.ROTATION_90 || display.rotation == Surface.ROTATION_270
        return if (isTurned) Size(height, width) else Size(width, height)
    }

    override fun onDestroy() {
        bringback.isScreenShown = false
        capture?.stop()
        line?.hangUp()
        getSystemService(DisplayManager::class.java).unregisterDisplayListener(turned)
        projection?.unregisterCallback(ended)
        projection?.stop()
        scope.cancel()
        super.onDestroy()
    }

    private fun notification(): Notification {
        getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel(CHANNEL, getString(R.string.channel_screen), NotificationManager.IMPORTANCE_LOW)
        )
        val stop = PendingIntent.getService(
            this,
            0,
            Intent(this, ScreenService::class.java),
            PendingIntent.FLAG_IMMUTABLE
        )
        return NotificationCompat.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(getString(R.string.screen_on))
            .setContentText(
                getString(if (TouchService.isOn) R.string.screen_controlled_text else R.string.screen_on_text)
            )
            .addAction(0, getString(R.string.screen_stop), stop)
            .setOngoing(true)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .build()
    }

    companion object {
        private const val TAG = "Screen"
        private const val CHANNEL = "screen"
        private const val NOTIFICATION = 7
        private const val YES = "yes"

        /** [yes] is what Android gave us after the person agreed. It counts for one time. */
        fun start(context: Context, yes: Intent) =
            ContextCompat.startForegroundService(context, Intent(context, ScreenService::class.java).putExtra(YES, yes))

        fun stop(context: Context) {
            context.stopService(Intent(context, ScreenService::class.java))
        }
    }
}
