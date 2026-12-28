package bringback.app

import android.Manifest
import android.content.SharedPreferences
import android.content.pm.ActivityInfo
import android.content.pm.PackageManager.PERMISSION_GRANTED
import android.content.res.Configuration
import android.os.Bundle
import android.view.WindowManager
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.edit
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.lifecycle.lifecycleScope
import bringback.link.ControlInput
import bringback.link.Desk
import bringback.link.DisplayLine
import bringback.link.LiveMessage
import bringback.link.LiveNews
import bringback.link.MacAddress
import bringback.link.PhoneIdentity
import bringback.link.Remote
import bringback.link.RemoteAction
import bringback.link.RemotePurpose
import bringback.link.RemoteState
import bringback.link.SoundLine
import bringback.link.UnlockResult
import java.io.IOException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** The Mac's screen on this phone, with a trackpad and a keyboard. It wants a finger each time. See decision 056. */
class ControlActivity : ComponentActivity() {
    sealed interface State {
        /** Waiting for the Mac, or for its person if [isAsking]. */
        data class Opening(val isAsking: Boolean = false) : State

        /** It stayed locked, because of [text]. */
        data class Locked(val text: Int) : State

        /** Control is open, but the Mac shows its lock screen. [problem] says why it still does. */
        data class MacLocked(val isSaved: Boolean, val problem: Int? = null, val isBusy: Boolean = false) : State

        data class Open(val address: String, val port: Int, val token: String) : State
    }

    private var state by mutableStateOf<State>(State.Opening())
    private val key by lazy { RemoteKey(this, RemotePurpose.CONTROL) }
    private val password by lazy { MacPassword(this) }
    private var remote: Remote? = null

    /** Whether the Mac was locked until this page has unlocked it. */
    private var hasUnlocked = false
    private var staysUnlocked = false
    private var isLeaving by mutableStateOf(false)

    /** Whether the Mac's own screen is black meanwhile, so that nobody there sees what happens here. */
    private var isPrivate by mutableStateOf(false)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        bringback.pages++
        enableEdgeToEdge()
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        // What is on the Mac does not belong into the list of recent apps, or into a screenshot by accident.
        if (!BuildConfig.IS_FOR_VIRTUAL_PHONE) window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        WindowCompat.getInsetsController(window, window.decorView).run {
            systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            hide(WindowInsetsCompat.Type.systemBars())
        }
        // Before there is a picture, or it would have to connect twice.
        turnAsLastTime()
        val last = getPreferences(MODE_PRIVATE)
        // Earlier versions only knew whether it was here. The sound then went to earphones, and the voice did not.
        val hadSpeaker = if (last.getBoolean(SPEAKER, false)) SoundWish.HERE else SoundWish.MAC
        val hadMicrophone = if (last.getBoolean(MICROPHONE, false)) SoundWish.PHONE else SoundWish.MAC
        sound.speaker(last.wish(SPEAKER_WISH) ?: hadSpeaker)
        sound.microphone((last.wish(MICROPHONE_WISH) ?: hadMicrophone).takeIf { mayRecord } ?: SoundWish.MAC)
        isPrivate = last.getBoolean(PRIVATE, false)
        val sidebar = Sidebar(last.getFloat(SIDEBAR, Sidebar.USUAL)) { last.edit { putFloat(SIDEBAR, it) } }
        setContent {
            BringbackTheme {
                BackHandler { leave() }
                val choice = SoundChoice(sound.route, ::chooseMicrophone, ::chooseSpeaker)
                val privacy = Privacy(isPrivate, ::choosePrivate)
                ControlPage(
                    state, ::say, ::line, tools, ::unlock, ::unlockMac, choice, privacy, sidebar, ::turn, ::leave
                )
                LaunchedEffect(state) {
                    val open = state as? State.Open
                    if (open == null) sound.stop() else sound.start(MacAddress(open.address, open.port), open.token)
                }
                if (isLeaving) {
                    LeaveQuestion({ isLeaving = false }) {
                        staysUnlocked = it
                        finish()
                    }
                }
            }
        }
        lifecycleScope.launch { bringback.controlNews.collect(::hear) }
        unlock()
    }

    /** The Mac has locked by itself or because of a touch, or somebody has unlocked it there. */
    private suspend fun hear(news: LiveNews.Control) {
        val now = state
        if (news.isLocked) {
            val why = if (isPrivate) R.string.unlock_touched else null
            if (now is State.Open) state = State.MacLocked(password.isSaved, why)
            return
        }
        if (now is State.MacLocked && !now.isBusy) {
            val address = bringback.macAddress()
            val token = remote?.token
            if (address != null && token != null) state = State.Open(address.host, address.port, token)
        }
        // Whoever unlocks it at the Mac gets the screen back. The choice still counts for the next time.
        if (isPrivate && !news.isCovered && state is State.Open) {
            isPrivate = false
            toast(R.string.private_over)
        }
    }

    private val speakerCall by lazy { SpeakerCall(this) }
    private val sound = MacSound(lifecycleScope, { speakerCall }, ::soundLine) { isMicrophone ->
        if (isMicrophone) chooseMicrophone(Spot.MAC) else chooseSpeaker(Spot.MAC)
        toast(if (isMicrophone) R.string.sound_missing else R.string.sound_not_given)
    }

    private val mayRecord get() = checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PERMISSION_GRANTED

    /** Android's question lies on top of this page, and that is no reason to lock the Mac. */
    private var isAsking = false
    private var wantedMicrophone = Spot.PHONE
    private val askToRecord = registerForActivityResult(ActivityResultContracts.RequestPermission()) { isAllowed ->
        isAsking = false
        if (isAllowed) chooseMicrophone(wantedMicrophone) else toast(R.string.sound_not_allowed)
    }

    private fun SharedPreferences.wish(key: String) =
        getString(key, null)?.let { name -> SoundWish.entries.find { it.name == name } }

    private fun chooseMicrophone(spot: Spot) {
        if (spot != Spot.MAC && !mayRecord) {
            isAsking = true
            wantedMicrophone = spot
            return askToRecord.launch(Manifest.permission.RECORD_AUDIO)
        }
        // The phone's own microphone stays chosen when earphones come, because most of them make a voice worse.
        val wish = SoundWish.of(spot, hasHeadset = true)
        getPreferences(MODE_PRIVATE).edit { putString(MICROPHONE_WISH, wish.name) }
        sound.microphone(wish)
    }

    private fun chooseSpeaker(spot: Spot) {
        val wish = SoundWish.of(spot, sound.route.headset != null)
        getPreferences(MODE_PRIVATE).edit { putString(SPEAKER_WISH, wish.name) }
        sound.speaker(wish)
    }

    private fun choosePrivate(isOn: Boolean) {
        getPreferences(MODE_PRIVATE).edit { putBoolean(PRIVATE, isOn) }
        isPrivate = isOn
        // A locked Mac is covered right before it is unlocked.
        if (state !is State.Open) return
        lifecycleScope.launch {
            if (isOn) coverOrSay() else remote?.command(RemoteAction.UNCOVER)
        }
    }

    /** True once the Mac's screen is black, or if nobody has asked for that. */
    private suspend fun cover(): Boolean =
        !isPrivate || (remote?.command(RemoteAction.COVER) as? RemoteState.Open)?.isCovered == true

    /** For a Mac that everybody can see already. Nothing is worse than before, but the person has to know. */
    private suspend fun coverOrSay() {
        val isBlack = cover()
        if (!isBlack) isPrivate = false
        if (isPrivate) {
            toast(R.string.private_on)
        } else if (!isBlack) {
            toast(R.string.private_failed)
        }
    }

    private fun toast(text: Int) =
        Toast.makeText(this, getString(text, getString(R.string.app_name)), Toast.LENGTH_LONG).show()

    private fun soundLine(): SoundLine? = try {
        bringback.pairedMac.load()?.let { SoundLine(KeystoreIdentity.load(), it.key) }
    } catch (_: IOException) {
        null
    }

    /** Works also while the phone itself does not turn its screen, and is kept for the next time. */
    private fun turn() {
        val isWide = resources.configuration.orientation != Configuration.ORIENTATION_LANDSCAPE
        getPreferences(MODE_PRIVATE).edit { putBoolean(IS_WIDE, isWide) }
        turn(isWide)
    }

    private fun turnAsLastTime() {
        val last = getPreferences(MODE_PRIVATE)
        if (last.contains(IS_WIDE)) turn(last.getBoolean(IS_WIDE, false))
    }

    private fun turn(isWide: Boolean) {
        requestedOrientation = if (isWide) {
            ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
        } else {
            ActivityInfo.SCREEN_ORIENTATION_SENSOR_PORTRAIT
        }
    }

    /** Whoever closes this decides about the Mac. In every other case, it locks, because nobody was asked. */
    private fun leave() {
        if (hasUnlocked && state is State.Open) isLeaving = true else finish()
    }

    private fun unlock() {
        state = State.Opening()
        lifecycleScope.launch {
            val now = open()
            state = now
            // One finger more, and nothing to press.
            if (now is State.MacLocked && now.isSaved) unlockMac(null)
        }
    }

    /** With the saved password if there is none [typed]. A typed one is kept once the Mac has taken it. */
    private fun unlockMac(typed: String?) {
        if ((state as? State.MacLocked)?.isBusy != false) return
        state = State.MacLocked(password.isSaved, isBusy = true)
        lifecycleScope.launch { state = unlocked(typed) }
    }

    private suspend fun unlocked(typed: String?): State {
        fun still(problem: Int) = State.MacLocked(password.isSaved, problem)
        val mac = load()?.second?.key ?: return State.Locked(R.string.text_away)
        val address = bringback.macAddress() ?: return still(R.string.text_away)
        val word = typed ?: password.read(mac)
            ?: return still(if (password.isSaved) R.string.control_not_unlocked else R.string.unlock_type_again)
        // Before anything of it can be seen in the room.
        if (!cover()) return still(R.string.private_not_unlocked)
        return when (remote?.unlock(word)) {
            UnlockResult.UNLOCKED -> {
                hasUnlocked = true
                if (typed != null && !password.keep(typed, mac)) {
                    Toast.makeText(this, R.string.unlock_not_kept, Toast.LENGTH_LONG).show()
                }
                val token = remote?.token ?: return State.Locked(R.string.control_not_unlocked)
                State.Open(address.host, address.port, token)
            }
            UnlockResult.WRONG -> {
                // Sending it again would only make macOS wait longer.
                if (typed == null) password.forget()
                still(R.string.unlock_wrong)
            }
            UnlockResult.PAUSED -> still(R.string.unlock_paused)
            UnlockResult.FAILED -> still(R.string.unlock_failed)
            // Usually it was closed after a while without a touch here. Then it takes one more finger.
            null -> open()
        }
    }

    private suspend fun open(): State {
        if (!key.hasScreenLock) return State.Locked(R.string.control_no_finger)
        val (identity, mac) = load() ?: return State.Locked(R.string.text_away)
        val address = bringback.macAddress() ?: return State.Locked(R.string.text_away)
        val remote = Remote(identity, mac.key, RemotePurpose.CONTROL) { bringback.connection?.address }
        this.remote = remote
        var now = remote.hello()
        if (now == RemoteState.Off) {
            state = State.Opening(isAsking = true)
            val new = try {
                withContext(Dispatchers.IO) { key.load() }
            } catch (_: IOException) {
                return State.Locked(R.string.control_not_unlocked)
            }
            now = remote.enroll(new)
        }
        if (now is RemoteState.Ready) {
            val nonce = now.nonce
            now = key.sign(remote.proof(nonce))?.let { remote.open(nonce, it) } ?: now
        }
        val token = remote.token
        return when (now) {
            is RemoteState.Open if token != null && now.isLocked -> State.MacLocked(password.isSaved)
            is RemoteState.Open if token != null -> {
                if (isPrivate) coverOrSay()
                State.Open(address.host, address.port, token)
            }
            RemoteState.Off, RemoteState.Refused -> State.Locked(R.string.remote_refused)
            RemoteState.Away -> State.Locked(R.string.text_away)
            RemoteState.OldMac -> State.Locked(R.string.line_old)
            else -> State.Locked(R.string.control_not_unlocked)
        }
    }

    private suspend fun load(): Pair<PhoneIdentity, PairedMac>? = withContext(Dispatchers.IO) {
        try {
            bringback.pairedMac.load()?.let { KeystoreIdentity.load() to it }
        } catch (_: IOException) {
            null
        }
    }

    private fun line(): DisplayLine? = try {
        bringback.pairedMac.load()?.let { DisplayLine(KeystoreIdentity.load(), it.key) }
    } catch (_: IOException) {
        null
    }

    private val tools = object : DeskTools {
        override suspend fun apps() = ask { address, token -> apps(address, token)?.second }

        override suspend fun menus() = ask { address, token -> menus(address, token) }

        override fun open(app: Desk.App) = tellIfNot { address, token -> open(address, token, app) }

        override fun choose(item: Desk.Item) = tellIfNot { address, token -> choose(address, token, item) }

        override fun snip(display: Int, area: Desk.Area?) {
            lifecycleScope.launch {
                val isComing = ask { address, token -> snip(address, token, display, area) }
                toast(if (isComing == true) R.string.snip_coming else R.string.snip_failed)
            }
        }

        private suspend fun <T> ask(question: suspend Desk.(MacAddress, String) -> T?): T? {
            val open = state as? State.Open ?: return null
            val (identity, mac) = load() ?: return null
            return Desk(identity, mac.key).question(MacAddress(open.address, open.port), open.token)
        }

        private fun tellIfNot(action: suspend Desk.(MacAddress, String) -> Boolean) {
            lifecycleScope.launch {
                if (ask(action) != true) {
                    Toast.makeText(this@ControlActivity, R.string.desk_changed, Toast.LENGTH_SHORT).show()
                }
            }
        }
    }

    private fun say(input: ControlInput) {
        val open = state as? State.Open ?: return
        bringback.line?.say(LiveMessage.Input(open.token, input))
    }

    /** Locked at the first sign of leaving. The question for the finger pauses this too, so not before. */
    override fun onPause() {
        super.onPause()
        if (state is State.Open && !isAsking) finish()
    }

    /** The question for the finger only pauses this. Whoever goes somewhere else leaves the Mac locked again. */
    override fun onStop() {
        super.onStop()
        if (state is State.MacLocked || isAsking) finish()
    }

    override fun onDestroy() {
        bringback.pages--
        sound.stop()
        remote?.let { remote ->
            bringback.later {
                if (staysUnlocked) remote.command(RemoteAction.KEEP_UNLOCKED)
                remote.command(RemoteAction.CLOSE)
            }
        }
        super.onDestroy()
    }

    private companion object {
        const val IS_WIDE = "isWide"
        const val MICROPHONE = "isMicrophone"
        const val SPEAKER = "isSpeaker"
        const val MICROPHONE_WISH = "microphoneWish"
        const val SPEAKER_WISH = "speakerWish"
        const val PRIVATE = "isPrivate"
        const val SIDEBAR = "sidebarWidth"
    }
}
