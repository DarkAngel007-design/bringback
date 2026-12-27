package bringback.app

import android.os.Bundle
import android.view.WindowManager
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.lifecycle.lifecycleScope
import bringback.link.ControlInput
import bringback.link.Desk
import bringback.link.DisplayLine
import bringback.link.LiveMessage
import bringback.link.MacAddress
import bringback.link.PhoneIdentity
import bringback.link.Remote
import bringback.link.RemoteAction
import bringback.link.RemotePurpose
import bringback.link.RemoteState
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

        data class Open(val address: String, val port: Int, val token: String) : State
    }

    private var state by mutableStateOf<State>(State.Opening())
    private val key by lazy { RemoteKey(this, RemotePurpose.CONTROL) }
    private var remote: Remote? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        // What is on the Mac does not belong into the list of recent apps, or into a screenshot by accident.
        if (!BuildConfig.IS_FOR_VIRTUAL_PHONE) window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        WindowCompat.getInsetsController(window, window.decorView).run {
            systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            hide(WindowInsetsCompat.Type.systemBars())
        }
        setContent {
            BringbackTheme { ControlPage(state, ::say, ::line, tools, ::unlock, ::finish) }
        }
        unlock()
    }

    private fun unlock() {
        state = State.Opening()
        lifecycleScope.launch { state = open() }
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
            now = remote.enroll(withContext(Dispatchers.IO) { key.load() })
        }
        if (now is RemoteState.Ready) {
            val nonce = now.nonce
            now = key.sign(remote.proof(nonce))?.let { remote.open(nonce, it) } ?: now
        }
        val token = remote.token
        return when (now) {
            is RemoteState.Open if token != null -> State.Open(address.host, address.port, token)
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
        if (state is State.Open) finish()
    }

    override fun onDestroy() {
        remote?.let { remote -> bringback.later { remote.command(RemoteAction.CLOSE) } }
        super.onDestroy()
    }
}
