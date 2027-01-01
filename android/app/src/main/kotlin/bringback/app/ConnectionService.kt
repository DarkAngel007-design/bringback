package bringback.app

import android.app.ForegroundServiceStartNotAllowedException
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.ActivityNotFoundException
import android.content.BroadcastReceiver
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.graphics.Bitmap
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.BatteryManager
import android.os.Build
import android.os.IBinder
import android.os.PersistableBundle
import android.os.PowerManager
import android.util.Log
import android.util.Size
import android.widget.Toast
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import androidx.core.net.toUri
import bringback.link.Arrival
import bringback.link.FileReceiver
import bringback.link.Fingerprint
import bringback.link.GuardAlert
import bringback.link.JobState
import bringback.link.LiveLine
import bringback.link.LiveMessage
import bringback.link.LiveNews
import bringback.link.MacAddress
import bringback.link.PhoneServer
import bringback.link.SentText
import bringback.link.TouchInput
import java.io.IOException
import java.net.InetAddress
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Keeps this phone and the Mac connected while they are paired, so either can send at any time. */
class ConnectionService : Service() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val notifications by lazy { getSystemService(NotificationManager::class.java) }
    private val awake by lazy {
        getSystemService(PowerManager::class.java)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "bringback:receiving")
            .apply { setReferenceCounted(false) }
    }
    private var server: PhoneServer? = null
    private var isRunning = false
    private var hasOfferedTouch = false

    /** Whether the Mac has said on this line that another phone is in use. */
    @Volatile
    private var isWaitingLine = false

    private val battery = BatteryWatch { bringback.line?.say(it) }

    /** Android only says it to apps that run anyway, and wakes none for it. */
    private val batteryNews = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = battery.changed(
            intent.getIntExtra(BatteryManager.EXTRA_LEVEL, -1),
            intent.getIntExtra(BatteryManager.EXTRA_SCALE, -1),
            intent.getIntExtra(BatteryManager.EXTRA_STATUS, -1)
        )
    }

    /** The last state of a job that the person has seen or heard of. */
    private var told: JobState? = null

    private val wifi = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) {
            wifis += network
            // Perhaps at home again. The line from anywhere then makes room for the direct one.
            if (bringback.connection?.address?.isFar == true) bringback.line?.hangUp()
            bringback.connection?.nudge()
        }

        override fun onLost(network: Network) {
            wifis -= network
        }
    }

    /** Any way to the internet, for coming from anywhere. */
    private val internet = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) {
            scope.launch { bringback.anywhere.networkChanged() }
            bringback.connection?.nudge()
        }
    }

    /** Going from one Wi-Fi to another, a phone has both for a moment, and hears last that the old one is gone. */
    private val wifis = ConcurrentHashMap.newKeySet<Network>()

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        notifications.createNotificationChannels(
            listOf(
                NotificationChannel(LINE, getString(R.string.channel_line), NotificationManager.IMPORTANCE_MIN),
                NotificationChannel(ARRIVED, getString(R.string.channel_arrived), NotificationManager.IMPORTANCE_HIGH),
                // Of its own, so that it can stay loud when files are quiet.
                NotificationChannel(WATCH, getString(R.string.channel_watch), NotificationManager.IMPORTANCE_HIGH)
            )
        )
        val request = NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
            // A phone hotspot or a Wi-Fi without internet is good enough for the two of us.
            .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .build()
        getSystemService(ConnectivityManager::class.java).run {
            registerNetworkCallback(request, wifi)
            registerDefaultNetworkCallback(internet)
        }
        val filter = IntentFilter(Intent.ACTION_BATTERY_CHANGED)
        ContextCompat.registerReceiver(this, batteryNews, filter, ContextCompat.RECEIVER_NOT_EXPORTED)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val status = status(bringback.connection?.state?.value)
        ServiceCompat.startForeground(this, STATUS, status, ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE)
        if (isRunning) {
            bringback.connection?.nudge()
        } else {
            isRunning = true
            scope.launch { connect() }
        }
        return START_STICKY
    }

    private suspend fun connect() {
        val (identity, mac) = try {
            withContext(Dispatchers.IO) { KeystoreIdentity.load() to bringback.pairedMac.load() }
        } catch (error: IOException) {
            Log.e(TAG, "Could not read the paired Mac", error)
            null to null
        }
        if (identity == null || mac == null) return stopSelf()
        val line = LiveLine(identity, mac.key)
        val port = try {
            withContext(Dispatchers.IO) {
                val folder = bringback.folder
                val picked = PickedShelf(this@ConnectionService, folder)
                val receiver = FileReceiver(
                    noBackupFilesDir.resolve("arriving"),
                    EitherShelf(DownloadsShelf(this@ConnectionService), picked, folder::isThere),
                    { text, error -> Log.w(TAG, text, error) },
                    ::take
                )
                PhoneServer(identity, mac.key, receiver, events(mac.key)).also { server = it }.start()
            }
        } catch (error: IOException) {
            // Sending to the Mac still works without it.
            Log.e(TAG, "Could not start to receive", error)
            return stopSelf()
        }
        val finder = MacFinder(this)
        val connection = StayConnected(
            object : Line {
                override suspend fun find(isThorough: Boolean): MacAddress? {
                    val host = lastHost() ?: mac.host
                    // A quick look at home first. Only if that fails, the long way round.
                    // This phone's own hotspot does not count as a Wi-Fi, but the Mac may be in it.
                    val mayBeNear = wifis.isNotEmpty() || withContext(Dispatchers.IO) { isNextTo(host) }
                    val near = if (mayBeNear) finder.find(mac.key, host, isThorough = false) else null
                    return near ?: bringback.anywhere.find()
                        ?: if (mayBeNear && isThorough) finder.find(mac.key, host) else null
                }

                override suspend fun hasBetter(address: MacAddress, isThorough: Boolean): Boolean {
                    if (!address.isFar || bringback.isInUse || wifis.isEmpty()) return false
                    val host = lastHost() ?: mac.host
                    val near = finder.find(mac.key, host, isThorough) ?: return false
                    withContext(Dispatchers.IO) { bringback.pairedMac.moved(mac.key, near.host) }
                    // The person may have opened something meanwhile.
                    return !bringback.isInUse
                }

                override fun hangUp() {
                    bringback.line?.hangUp()
                }

                override suspend fun hold(address: MacAddress, opened: () -> Unit) = line.hold(address, port, {
                    hear(it, mac.key)
                }) {
                    if (!address.isFar) {
                        bringback.pairedMac.moved(mac.key, address.host)
                        scope.launch { bringback.anywhere.close() }
                    }
                    isWaitingLine = false
                    // In this order, because the question comes on the same line.
                    scope.launch { battery.lineOpened() }
                    opened()
                    // Each time, because the person may have turned it on at the Mac by now.
                    scope.launch(Dispatchers.IO) { line.say(LiveMessage.Anywhere(bringback.anywhere.id())) }
                }
            }
        )
        // Also when the person leaves the app while something waits. What is over is told only once.
        scope.launch {
            combine(bringback.jobState, bringback.watching) { state, watching -> state to (watching > 0) }
                .distinctUntilChanged()
                .collect { (state, isWatched) ->
                    val isOver = state == JobState.DONE || state == JobState.FAILED
                    if (state != null && (state != told || !isOver)) tell(state)
                    if (isWatched || isOver) told = state
                }
        }
        bringback.anywhere.server = port
        bringback.connection = connection
        bringback.line = line
        scope.launch {
            combine(connection.state, bringback.isWaiting) { state, _ -> state }
                .collect { notifications.notify(STATUS, status(it)) }
        }
        connection.run()
    }

    /** Null also if the note about the Mac cannot be read. It is only a hint. */
    private suspend fun lastHost(): String? = withContext(Dispatchers.IO) {
        try {
            bringback.pairedMac.load()?.host
        } catch (error: IOException) {
            Log.w(TAG, "Could not read where the Mac was", error)
            null
        }
    }

    private fun events(mac: Fingerprint) = object : PhoneServer.Events {
        override fun macSeenAt(address: InetAddress) = macIsAt(address)

        override fun unpaired() = bringback.macLeft(mac)

        override fun problem(what: String, error: Throwable) {
            Log.w(TAG, what, error)
        }

        override fun text(text: SentText) {
            scope.launch { copy(text) }
        }

        override fun alert(alert: GuardAlert): Boolean {
            val isNew = bringback.alerts.all.value.none { it.id == alert.id }
            val visit = bringback.alerts.add(alert) ?: return false
            if (isNew) tell(visit)
            return true
        }
    }

    /** Into the clipboard. Android allows writing at any time, and only reading needs an app in front. */
    private fun copy(sent: SentText) {
        sent.calendarDay?.let { day ->
            val time = sent.calendarTime?.let(java.time.LocalTime::parse)
            val date = java.time.LocalDate.parse(day)
            val zone = if (time == null) java.time.ZoneOffset.UTC else java.time.ZoneId.systemDefault()
            val begin = date.atTime(time ?: java.time.LocalTime.MIDNIGHT).atZone(zone).toInstant().toEpochMilli()
            val intent = Intent(Intent.ACTION_INSERT, android.provider.CalendarContract.Events.CONTENT_URI)
                .putExtra(android.provider.CalendarContract.Events.TITLE, sent.text)
                .putExtra(android.provider.CalendarContract.EXTRA_EVENT_BEGIN_TIME, begin)
                .putExtra(android.provider.CalendarContract.EXTRA_EVENT_ALL_DAY, time == null)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            offerIntent(intent, "Review calendar entry", sent.text)
            return
        }
        val clip = ClipData.newPlainText(getString(R.string.arrived_text), sent.text)
        if (sent.isCode) {
            // Keeps it out of the little preview that Android shows.
            val secret = PersistableBundle()
            secret.putBoolean("android.content.extra.IS_SENSITIVE", true)
            clip.description.extras = secret
        }
        getSystemService(ClipboardManager::class.java).setPrimaryClip(clip)
        if (sent.opens) {
            offerLink(sent.text)
        } else if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            // Later versions of Android show by themselves what was copied.
            Toast.makeText(this, R.string.text_from_mac, Toast.LENGTH_SHORT).show()
        }
    }

    /** Opens it right away while the person looks at this app. Otherwise Android wants a tap first. */
    private fun offerLink(link: String) {
        val view = Intent(Intent.ACTION_VIEW, link.toUri()).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        offerIntent(view, getString(R.string.link_from_mac), link)
    }

    private fun offerIntent(view: Intent, title: String, detail: String) {
        if (bringback.watchers > 0) {
            try {
                return startActivity(view)
            } catch (error: ActivityNotFoundException) {
                Log.w(TAG, "No app opens links", error)
            }
        }
        val open = PendingIntent.getActivity(this, detail.hashCode(), view, PendingIntent.FLAG_IMMUTABLE)
        val notification = NotificationCompat.Builder(this, ARRIVED)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(title)
            .setContentText(detail)
            .setContentIntent(open)
            .setAutoCancel(true)
            .build()
        notifications.notify(LINK, notification)
    }

    private fun hear(news: LiveNews, mac: Fingerprint) {
        when (news) {
            is LiveNews.Anywhere -> scope.launch(Dispatchers.IO) { bringback.anywhere.mac = news.id }
            is LiveNews.Turn -> turn(news.isActive)
            LiveNews.Battery -> scope.launch { battery.asked() }
            LiveNews.Unpaired -> scope.launch(Dispatchers.IO) { bringback.macLeft(mac) }
            is LiveNews.Job -> bringback.jobState.value = news.state
            is LiveNews.Display -> scope.launch {
                bringback.isDisplayWanted.value = news.isWanted
                if (news.isWanted) {
                    offer(DisplayActivity::class.java, DISPLAY, R.string.display_wanted, R.string.display_wanted_text)
                } else {
                    notifications.cancel(DISPLAY)
                }
            }
            is LiveNews.Control -> bringback.controlNews.tryEmit(news)
            is LiveNews.Touch -> scope.launch { touch(news.input) }
            is LiveNews.Screen -> scope.launch { if (news.isWanted) askForScreen() else stopScreen() }
        }
    }

    /** Opens the page right away in front of this app. Elsewhere, it needs a tap first. */
    private suspend fun offer(page: Class<*>, id: Int, title: Int, text: Int) {
        val open = Intent(this, page).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (bringback.watchers > 0) {
            val before = bringback.openings
            startActivity(open)
            // Just after the person has left the app, Android blocks this and tells nobody.
            delay(700)
            if (bringback.openings != before) return
        }
        val notification = NotificationCompat.Builder(this, ARRIVED)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(getString(title))
            .setContentText(getString(text))
            .setContentIntent(PendingIntent.getActivity(this, id, open, PendingIntent.FLAG_IMMUTABLE))
            .setAutoCancel(true)
            // As long as the Mac waits.
            .setTimeoutAfter(60_000)
            .build()
        notifications.notify(id, notification)
    }

    private suspend fun askForScreen() {
        hasOfferedTouch = false
        offer(ScreenActivity::class.java, SCREEN, R.string.screen_wanted, R.string.screen_wanted_text)
    }

    /** On a line that has waited, nothing else works. So when the turn comes, this phone calls again. */
    private fun turn(isActive: Boolean) {
        if (isActive && isWaitingLine) {
            bringback.connection?.nudge()
            bringback.line?.hangUp()
        } else {
            isWaitingLine = !isActive
            bringback.isWaiting.value = !isActive
        }
    }

    /** From the Mac's mouse or keyboard. Without the permission, the person hears of it once for each time. */
    private suspend fun touch(input: TouchInput) {
        if (!bringback.isScreenShown) return
        if (TouchService.isOn) return TouchService.take(input)
        if (hasOfferedTouch) return
        hasOfferedTouch = true
        offer(TouchActivity::class.java, TOUCH, R.string.touch_wanted, R.string.touch_wanted_text)
    }

    private fun stopScreen() {
        notifications.cancel(SCREEN)
        ScreenService.stop(this)
    }

    /** Says that something waits, and not what. That is only for the open remote. */
    private fun tell(state: JobState) {
        val text = when (state) {
            JobState.AWAITING_APPROVAL -> R.string.job_waits
            JobState.DONE -> R.string.job_done
            JobState.FAILED -> R.string.job_failed
            else -> null
        }
        if (text == null || bringback.watchers > 0) return notifications.cancel(JOB)
        val intent = Intent(this, MainActivity::class.java).setAction(MainActivity.REMOTE)
        val open = PendingIntent.getActivity(this, JOB, intent, PendingIntent.FLAG_IMMUTABLE)
        val notification = NotificationCompat.Builder(this, ARRIVED)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(getString(text))
            .setContentText(getString(R.string.job_open_remote))
            .setContentIntent(open)
            .setAutoCancel(true)
            .build()
        notifications.notify(JOB, notification)
    }

    /** Somebody is at the Mac. The newest one replaces the last, and the page behind it has all of them. */
    private fun tell(visit: Visit) {
        val open = PendingIntent.getActivity(
            this,
            GUARD,
            Intent(this, AlertsActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_IMMUTABLE
        )
        fun plain() = NotificationCompat.Builder(this, WATCH)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(getString(visit.what.words()))
            .setContentText(getString(R.string.alert_open))
            .setWhen(visit.at)
            .setShowWhen(true)
            .setCategory(NotificationCompat.CATEGORY_ALARM)
            .setContentIntent(open)
            .setAutoCancel(true)
        val picture = visit.photo?.picture()
        val notification = plain()
            .setLargeIcon(picture)
            .setStyle(
                picture?.let {
                    NotificationCompat.BigPictureStyle().bigPicture(it).bigLargeIcon(null as Bitmap?)
                }
            )
            // On the lock screen of this phone, others see that it happened, and not who it was.
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPublicVersion(plain().build())
            .build()
        notifications.notify(GUARD, notification)
    }

    /** The Mac has called us. If it did so from a new address, that is where to find it from now on. */
    private fun macIsAt(address: InetAddress) {
        val connection = bringback.connection ?: return
        val host = address.hostAddress ?: return
        // Through the way from anywhere, it seems to come from this phone.
        if (connection.address != null || host == Anywhere.HERE) return
        bringback.pairedMac.load()?.let { bringback.pairedMac.moved(it.key, host) }
        connection.nudge()
    }

    private fun take(arrival: Arrival) {
        when (arrival) {
            is Arrival.Coming -> awake.acquire(LONGEST_SILENCE)
            is Arrival.Saved -> {
                if (awake.isHeld) awake.release()
                val now = System.currentTimeMillis()
                bringback.history.add(
                    Past(arrival.id, Past.Way.RECEIVED, arrival.name, now, arrival.mimeType, arrival.place)
                )
                tell(arrival)
            }
            is Arrival.Stopped -> if (awake.isHeld) awake.release()
        }
        bringback.arrivals.take(arrival)
    }

    private fun status(state: StayConnected.State?): Notification {
        val text = state.words(bringback.isWaiting.value)
        val open = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE
        )
        return NotificationCompat.Builder(this, LINE)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(getString(text))
            .setContentIntent(open)
            .setOngoing(true)
            .setSilent(true)
            .setShowWhen(false)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_DEFERRED)
            .build()
    }

    /** One notification for each file, with its picture, and a tap opens it. */
    private fun tell(file: Arrival.Saved) {
        // Whoever looks at the app sees it there.
        if (bringback.watchers > 0) return
        val arrived = Arrived(file.id, file.name, 1f, file.mimeType, file.place.toUri())
        val picture = picture(arrived)
        val open = PendingIntent.getActivity(
            this,
            file.id.hashCode(),
            arrived.viewing(),
            PendingIntent.FLAG_IMMUTABLE
        )
        val notification = NotificationCompat.Builder(this, ARRIVED)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(file.name)
            .setContentText(getString(R.string.arrived_text))
            .setLargeIcon(picture)
            .setStyle(
                picture?.let {
                    NotificationCompat.BigPictureStyle().bigPicture(it).bigLargeIcon(null as Bitmap?)
                }
            )
            .setContentIntent(open)
            .setAutoCancel(true)
            .build()
        notifications.notify(file.id, NEW_FILE, notification)
    }

    private fun picture(file: Arrived): Bitmap? = try {
        file.uri?.let { contentResolver.loadThumbnail(it, Size(PICTURE, PICTURE), null) }
    } catch (_: Exception) {
        // The file has arrived, with a picture or without.
        null
    }

    override fun onDestroy() {
        unregisterReceiver(batteryNews)
        getSystemService(ConnectivityManager::class.java).run {
            unregisterNetworkCallback(wifi)
            unregisterNetworkCallback(internet)
        }
        val anywhere = bringback.anywhere
        CoroutineScope(Dispatchers.IO).launch { anywhere.close() }
        scope.cancel()
        bringback.connection = null
        bringback.line = null
        // Closing sockets counts as using the network, which Android does not allow on this thread.
        server?.let { Thread(it::close).start() }
        if (awake.isHeld) awake.release()
        super.onDestroy()
    }

    /** After the phone was restarted, or this app was updated. */
    class Starter : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action in setOf(Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED)) start(context)
        }
    }

    companion object {
        private const val TAG = "Connection"
        private const val LINE = "line"
        private const val ARRIVED = "arrived"
        private const val WATCH = "watch"
        private const val STATUS = 3
        private const val NEW_FILE = 4
        private const val LINK = 5
        private const val TOUCH = 10

        /** "Your Mac needs your OK". Not needed any more once the app is open. */
        const val JOB = 6

        /** "Somebody is at your Mac". Not needed any more once their page is open. */
        const val GUARD = 11

        /** "Show your screen on your Mac?" */
        const val SCREEN = 8

        /** "Use this phone as a display?" */
        const val DISPLAY = 9
        private const val PICTURE = 640

        /** The phone may sleep again if nothing at all arrived for this long. */
        private const val LONGEST_SILENCE = 2 * 60 * 1000L

        /** Starts it, or has it look for the Mac at once. Without a paired Mac, it ends by itself. */
        fun start(context: Context) {
            try {
                ContextCompat.startForegroundService(context, Intent(context, ConnectionService::class.java))
            } catch (error: ForegroundServiceStartNotAllowedException) {
                // Android sometimes says no while the app is in the background. Opening the app starts it.
                Log.w(TAG, "Not allowed to connect right now", error)
            }
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, ConnectionService::class.java))
        }
    }
}

/** What to call this state, in a few words. */
fun StayConnected.State?.words(isWaiting: Boolean): Int = when (this) {
    is StayConnected.State.Here -> if (isWaiting) R.string.line_waiting else R.string.line_here
    StayConnected.State.Away -> R.string.line_away
    StayConnected.State.Looking, null -> R.string.line_looking
    is StayConnected.State.Trouble -> when (why) {
        LiveLine.End.OLD_MAC -> R.string.line_old
        LiveLine.End.REFUSED -> R.string.line_refused
        LiveLine.End.BLOCKED, LiveLine.End.LOST -> R.string.line_blocked
    }
}

/** What the person can do about it. */
fun StayConnected.State.Trouble.help(): Int = when (why) {
    LiveLine.End.OLD_MAC -> R.string.help_old
    LiveLine.End.REFUSED -> R.string.help_refused
    LiveLine.End.BLOCKED, LiveLine.End.LOST -> R.string.help_blocked
}

/** Opens the file in whichever app the person uses for it. */
fun Arrived.viewing(): Intent = Intent(Intent.ACTION_VIEW)
    .setDataAndType(uri, mimeType)
    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
