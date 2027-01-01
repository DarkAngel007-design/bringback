package bringback.app

import android.app.Application
import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.net.Uri
import android.util.Log
import android.widget.Toast
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.core.content.ContextCompat
import bringback.link.FileSender
import bringback.link.FileSource
import bringback.link.Fingerprint
import bringback.link.Goodbye
import bringback.link.Job
import bringback.link.JobState
import bringback.link.LiveLine
import bringback.link.LiveMessage
import bringback.link.LiveNews
import bringback.link.MacAddress
import bringback.link.PreparedFile
import bringback.link.Remote
import bringback.link.RemoteAction
import bringback.link.RemotePurpose
import bringback.link.RemoteState
import bringback.link.SentText
import bringback.link.TextSender
import bringback.link.TransferException
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.util.UUID
import kotlin.time.Duration.Companion.days
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job as Task
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/** Holds what must outlive a screen: the paired Mac and the files on their way. */
class BringbackApp : Application() {
    val pairedMac by lazy { PairedMacStore(noBackupFilesDir.resolve("paired-mac")) }
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    val queue by lazy { SendQueue(scope, RealCourier(this), ::remember) }
    val history by lazy {
        History(noBackupFilesDir.resolve("history")) { Log.w("History", "Could not save the history", it) }
    }

    /** How many screens show the files right now. Without any, a problem needs a notification. */
    val watching = MutableStateFlow(0)
    var watchers: Int by watching::value

    val arrivals = Arrivals()

    /** Where files from the Mac are kept. */
    val folder by lazy { PickedFolder(this) }

    /** Light, dark, or like the phone. */
    val shade by lazy { ShadeChoice(this) }

    /** Who was at the Mac while it was locked. They stay after unpairing, or a thief could delete them there. */
    val alerts by lazy { Alerts(noBackupFilesDir.resolve("alerts")) }

    /** Such a photo, for somebody else. */
    val evidence by lazy { Evidence(this) }

    /** The way to the Mac outside of its Wi-Fi. */
    val anywhere by lazy { Anywhere(this) }

    /** What the agent on the Mac is doing, without what it is about. */
    val jobState = MutableStateFlow<JobState?>(null)

    /** Each time the Mac locks or opens while this phone controls it. */
    val controlNews = MutableSharedFlow<LiveNews.Control>(extraBufferCapacity = 8)

    /** Whether the person at the Mac wants to use this phone as a display. */
    val isDisplayWanted = MutableStateFlow(false)

    /** Whether the Mac uses another one of its saved phones. This one stays connected, and waits. */
    val isWaiting = MutableStateFlow(false)

    /** Makes the Mac use this phone. Returns once it does, or after a while without it. */
    suspend fun takeTurn() {
        if (!isWaiting.value || line?.say(LiveMessage.Take) != true) return
        withTimeoutOrNull(8.seconds) { isWaiting.first { !it } }
    }

    /** Where the Mac is, if it is there. Whoever asks wants something from it, so this phone takes its turn. */
    suspend fun macAddress(): MacAddress? {
        takeTurn()
        return connection?.address
    }

    /** Whether the Mac shows this screen right now. Only then do its mouse and keyboard work here. */
    @Volatile
    var isScreenShown = false

    /** How many pages show or control the Mac right now. */
    var pages = 0

    /** Something is on its way that should not be interrupted without need. */
    val isInUse: Boolean
        get() = pages > 0 || isScreenShown || queue.files.value.any { it.state is Sending.State.Moving }

    /** How often one of the pages that the Mac opens has opened, because Android may block that. */
    var openings = 0

    /** Set when a notification about a job was tapped, so that the app opens the remote. */
    var wantsRemote by mutableStateOf(false)

    /** Set while the service keeps the line to the Mac open. */
    var connection by mutableStateOf<StayConnected?>(null)

    @Volatile
    var line: LiveLine? = null

    /** The Mac that the person has left, until it knows. */
    val goodbyes by lazy { PairedMacStore(leftFile) }
    private val leftFile by lazy { noBackupFilesDir.resolve("left-mac") }
    private var leaving: Task? = null
    private val goodbyePauses = listOf(0.seconds, 3.seconds, 10.seconds) + List(30) { 30.seconds }

    private val mutablePartings = MutableSharedFlow<Unit>(extraBufferCapacity = 1)

    /** Each time the person has unpaired on the Mac. */
    val partings: SharedFlow<Unit> = mutablePartings.asSharedFlow()

    /** What the person has picked in the app and not sent yet. */
    var picked by mutableStateOf(emptyList<Uri>())

    /** What the person has put away with Hide or Done. The home screen shows the rest in large. */
    var seen by mutableStateOf(emptySet<Pair<Long, Boolean>>())

    /** Also outlives a turn of the phone, but it locks when the person leaves. */
    val remote by lazy { RemoteModel(scope, RealRemoteWorld(this)) }

    /** What was sent and is off the home screen, because the person has seen that it is there. */
    var putAway by mutableStateOf(emptySet<Long>())

    override fun onCreate() {
        super.onCreate()
        shade.apply()
        scope.launch(Dispatchers.IO) {
            history.load()
            alerts.load()
            evidence.tidy()
            // Android does not always tell an app that it was updated. So whatever has started this one, connect.
            if (pairedMac.isThere) ConnectionService.start(this@BringbackApp)
        }
        sayGoodbye()
    }

    /** The person has seen how these are going. */
    fun saw(files: List<Sending>) {
        seen = files.looks()
        if (files.all { it.isOver }) putAway = files.map { it.id }.toSet()
    }

    /** Puts a file that is on the Mac now into the history, with a picture while we may still read it. */
    private fun remember(file: Sending) {
        val at = System.currentTimeMillis()
        scope.launch(Dispatchers.IO) {
            val picture = file.uri?.let { Pictures.load(this@BringbackApp, it) }?.let { image ->
                val bytes = ByteArrayOutputStream()
                image.asAndroidBitmap().compress(Bitmap.CompressFormat.JPEG, 80, bytes)
                bytes.toByteArray()
            }
            history.add(Past("sent-${UUID.randomUUID()}", Past.Way.SENT, file.name, at), picture)
        }
    }

    suspend fun sendText(text: SentText): TextSender.End {
        val (identity, mac) = try {
            withContext(Dispatchers.IO) { KeystoreIdentity.load() to pairedMac.load() }
        } catch (_: IOException) {
            return TextSender.End.AWAY
        }
        if (mac == null) return TextSender.End.AWAY
        return TextSender(identity, mac.key).send(text) {
            macAddress() ?: MacFinder(this).find(mac.key, mac.host, isThorough = false)
        }
    }

    /** Sends what was copied, and says how it went. [sent] is called after text has arrived. */
    fun sendCopied(copied: SharedFiles.Copied?, sent: () -> Unit = {}) {
        val text = copied?.text?.let(SentText::of)
        when {
            copied == null -> say(R.string.nothing_copied)
            copied.uris.isEmpty() && text != null -> scope.launch {
                val end = sendText(text)
                say(end.words(text))
                if (end == TextSender.End.THERE) sent()
            }
            // Pictures, files, and text that is too long for a clipboard.
            else -> send(copied.uris, copied.text)
        }
    }

    /** Goes on also when the page that wants it is closed. */
    fun later(work: suspend () -> Unit) {
        scope.launch { work() }
    }

    private fun say(text: Int) = Toast.makeText(this, text, Toast.LENGTH_LONG).show()

    /** Trusts [mac] no longer, unless another one has taken its place already. */
    fun macLeft(mac: Fingerprint) {
        val current = try {
            pairedMac.load()?.key
        } catch (_: IOException) {
            null
        }
        if (current != null && current != mac) return
        forgetMac()
        mutablePartings.tryEmit(Unit)
    }

    /** The person has unpaired here. If the Mac cannot hear it now, it does later. */
    suspend fun leaveMac() = withContext(Dispatchers.IO) {
        val mac = try {
            pairedMac.load()
        } catch (_: IOException) {
            null
        }
        val address = connection?.address
        try {
            val isHeard = line?.sayUnpaired() == true ||
                (mac != null && address != null && Goodbye(KeystoreIdentity.load(), mac.key).say(address))
            if (!isHeard && mac != null) goodbyes.save(mac)
        } catch (error: IOException) {
            // The person wants to be rid of it, whether the Mac hears of it or not.
            Log.w("Goodbye", "Could not tell the Mac", error)
        }
        forgetMac()
        sayGoodbye()
    }

    /** Tells the Mac that was left while it was away. It tries for a while, and again when the app opens. */
    fun sayGoodbye() {
        if (leaving?.isActive == true) return
        leaving = scope.launch(Dispatchers.IO) {
            // A Mac that was not there for so long has most likely forgotten this phone too, or is gone.
            if (System.currentTimeMillis() - leftFile.lastModified() > 7.days.inWholeMilliseconds) goodbyes.forget()
            for (pause in goodbyePauses) {
                delay(pause)
                try {
                    val mac = goodbyes.load() ?: return@launch
                    val address = MacFinder(this@BringbackApp).find(mac.key, mac.host) ?: continue
                    // The person may have paired the two again while we were looking.
                    if (goodbyes.load() == null) return@launch
                    if (Goodbye(KeystoreIdentity.load(), mac.key).say(address)) return@launch goodbyes.forget()
                } catch (error: IOException) {
                    Log.w("Goodbye", "Could not tell the Mac", error)
                }
            }
        }
    }

    fun forgetMac() {
        ConnectionService.stop(this)
        pairedMac.forget()
        // The next Mac asks its own person, about a new key.
        RemotePurpose.entries.forEach { RemoteKey(this, it).forget() }
        MacPassword(this).forget()
        anywhere.forget()
        jobState.value = null
        isWaiting.value = false
        arrivals.forget()
    }

    /**
     * Hands files to the service that sends them. The permission to read them goes along, and lasts
     * until the service ends, also when the app they come from is closed.
     */
    fun send(uris: List<Uri>, text: String? = null, shareAction: String? = null) {
        val intent = Intent(this, SendService::class.java)
            .putExtra(Intent.EXTRA_TEXT, text)
            .putExtra("share_action", shareAction)
        if (uris.isNotEmpty()) {
            val clip = ClipData.newRawUri(null, uris.first())
            uris.drop(1).forEach { clip.addItem(ClipData.Item(it)) }
            intent.clipData = clip
            intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        try {
            ContextCompat.startForegroundService(this, intent)
        } catch (_: SecurityException) {
            // The other app has no right to pass this on. Reading it will fail, and then the person hears why.
            ContextCompat.startForegroundService(this, intent.setFlags(0))
        }
    }
}

val Context.bringback: BringbackApp get() = applicationContext as BringbackApp

/** The remote over the secure link, with its own key in the Keystore. */
private class RealRemoteWorld(private val app: BringbackApp) : RemoteWorld {
    private val key = RemoteKey(app)
    private var remote: Pair<Fingerprint, Remote>? = null

    override val hasScreenLock get() = key.hasScreenLock

    override suspend fun hello() = with { it.hello() }

    override suspend fun enroll() = with { it.enroll(withContext(Dispatchers.IO) { key.load() }) }

    override suspend fun open(nonce: String): RemoteState? = with { remote ->
        key.sign(remote.proof(nonce))?.let { remote.open(nonce, it) } ?: RemoteState.Ready(nonce)
    }

    override suspend fun command(action: RemoteAction, value: Int?) = with { it.command(action, value) }

    override suspend fun job(): Job? = remote?.second?.job()

    override suspend fun decide(job: Job, isApproved: Boolean): Job? = remote?.second?.decide(job, isApproved)

    private suspend fun with(work: suspend (Remote) -> RemoteState): RemoteState {
        val (identity, mac) = try {
            withContext(Dispatchers.IO) { KeystoreIdentity.load() to app.pairedMac.load() }
        } catch (_: IOException) {
            return RemoteState.Away
        }
        if (mac == null) return RemoteState.Away
        val now = remote?.takeIf { it.first == mac.key }?.second ?: Remote(identity, mac.key) {
            app.macAddress() ?: MacFinder(app).find(mac.key, mac.host, isThorough = false)
        }.also { remote = mac.key to it }
        return work(now)
    }
}

/** What to tell the person after text was sent. */
fun TextSender.End.words(text: SentText): Int = when (this) {
    TextSender.End.THERE -> if (text.opens) R.string.link_there else R.string.text_there
    TextSender.End.AWAY -> R.string.text_away
    TextSender.End.OLD_MAC -> R.string.line_old
}

/** Finds the paired Mac and sends over the secure link. */
private class RealCourier(private val app: BringbackApp) : Courier {
    private val finder = MacFinder(app)

    override suspend fun prepare(source: FileSource): PreparedFile = FileSender.prepare(source)

    override suspend fun send(file: PreparedFile, progress: (Long) -> Unit) {
        val (identity, mac) = withContext(Dispatchers.IO) { KeystoreIdentity.load() to app.pairedMac.load() }
        // It was unpaired while files were waiting.
        if (mac == null) throw TransferException.Unreachable()
        var host = mac.host
        FileSender(identity, mac.key).send(file, {
            (app.macAddress() ?: finder.find(mac.key, host))?.also {
                host =
                    it.host
            }
        }, progress)
        // Only now is it certain that the right Mac is at this address. Next time, it is asked there first.
        if (host != mac.host &&
            host != Anywhere.HERE
        ) {
            withContext(Dispatchers.IO) { app.pairedMac.moved(mac.key, host) }
        }
    }

    override suspend fun forget(file: PreparedFile) {
        val (identity, mac) = withContext(Dispatchers.IO) { KeystoreIdentity.load() to app.pairedMac.load() }
        if (mac == null) return
        val address = app.macAddress() ?: finder.find(mac.key, mac.host) ?: return
        FileSender(identity, mac.key).forget(file, address)
    }
}
