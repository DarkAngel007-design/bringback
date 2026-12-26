package bringback.app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.IBinder
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Keeps the app alive while files are on their way, also when the screen is off. */
class SendService : Service() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val notifications by lazy { getSystemService(NotificationManager::class.java) }
    private val awake by lazy {
        getSystemService(PowerManager::class.java)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "bringback:sending")
            .apply { setReferenceCounted(false) }
    }
    private var newestStart = 0
    private var opening = 0

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        val name = getString(R.string.channel_sending)
        notifications.createNotificationChannel(NotificationChannel(CHANNEL, name, NotificationManager.IMPORTANCE_LOW))
        scope.launch { bringback.queue.files.collect(::update) }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        newestStart = startId
        ServiceCompat.startForeground(
            this,
            SENDING,
            progress(bringback.queue.files.value),
            ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE
        )
        if (intent?.action == STOP) {
            bringback.queue.stop()
            end()
            return START_NOT_STICKY
        }
        notifications.cancel(FAILED)
        val clip = intent?.clipData
        val uris = (0 until (clip?.itemCount ?: 0)).mapNotNull { clip?.getItemAt(it)?.uri }
        val text = intent?.getStringExtra(Intent.EXTRA_TEXT)
        opening++
        scope.launch {
            // Asking other apps for the names can take a while.
            val files = withContext(Dispatchers.IO) { SharedFiles.open(this@SendService, uris, text) }
            opening--
            bringback.queue.add(files)
            update(bringback.queue.files.value)
        }
        return START_NOT_STICKY
    }

    private fun update(files: List<Sending>) {
        if (opening > 0) return
        if (files.any { !it.isOver }) {
            awake.acquire(LONGEST_SILENCE)
            notifications.notify(SENDING, progress(files))
            return
        }
        val failed = files.count { it.state is Sending.State.Failed }
        if (failed > 0 && bringback.watchers == 0) notifications.notify(FAILED, failure(failed))
        end()
    }

    private fun end() {
        if (awake.isHeld) awake.release()
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        stopSelf(newestStart)
    }

    override fun onDestroy() {
        scope.cancel()
        super.onDestroy()
    }

    private fun progress(files: List<Sending>): Notification {
        val count = maxOf(1, files.size)
        val done = files.sumOf { file ->
            when (val state = file.state) {
                is Sending.State.Moving -> state.sent.toDouble() / maxOf(1, state.total)
                else -> if (file.isOver) 1.0 else 0.0
            }
        }
        val stop = PendingIntent.getService(
            this,
            0,
            Intent(this, SendService::class.java).setAction(STOP),
            PendingIntent.FLAG_IMMUTABLE
        )
        return NotificationCompat.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(resources.getQuantityString(R.plurals.notify_sending, count, count))
            .setProgress(PARTS, (done / count * PARTS).toInt(), files.none { it.state is Sending.State.Moving })
            .setContentIntent(openApp())
            .addAction(0, getString(R.string.stop), stop)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_DEFERRED)
            .build()
    }

    private fun failure(count: Int): Notification = NotificationCompat.Builder(this, CHANNEL)
        .setSmallIcon(R.drawable.ic_notification)
        .setContentTitle(resources.getQuantityString(R.plurals.notify_failed, count, count))
        .setContentText(getString(R.string.notify_failed_text))
        .setContentIntent(openApp())
        .setAutoCancel(true)
        .build()

    private fun openApp(): PendingIntent =
        PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)

    private companion object {
        const val CHANNEL = "sending"
        const val SENDING = 1
        const val FAILED = 2
        const val PARTS = 1000
        const val STOP = "stop"

        /** The phone may sleep again if nothing at all happened for this long. */
        const val LONGEST_SILENCE = 15 * 60 * 1000L
    }
}
