package bringback.app

import bringback.link.RemoteAction
import bringback.link.RemoteState
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/** What the remote needs from the rest of the app. A test can stand in for it. */
interface RemoteWorld {
    /** Whether this phone has a PIN, a pattern or a password. */
    val hasScreenLock: Boolean

    suspend fun hello(): RemoteState

    suspend fun enroll(): RemoteState

    /** Asks for a finger or the PIN. Null if the person did not give it. */
    suspend fun open(nonce: String): RemoteState?

    suspend fun command(action: RemoteAction, value: Int? = null): RemoteState
}

/** Decides what the Remote tab shows. The person has to unlock it each time. */
class RemoteModel(private val scope: CoroutineScope, private val world: RemoteWorld) {
    sealed interface Screen {
        /** [problem] says why it did not open. */
        data class Locked(val problem: Problem? = null) : Screen

        /** Waiting for the Mac, or for its person if [isAsking]. */
        data class Working(val isAsking: Boolean = false) : Screen

        /** [left] counts the seconds until it locks by itself. */
        data class Open(val left: Int, val volume: Int?, val isAwake: Boolean) : Screen
    }

    enum class Problem { NO_SCREEN_LOCK, REFUSED, AWAY, OLD_MAC, NOT_UNLOCKED }

    private val mutableScreen = MutableStateFlow<Screen>(Screen.Locked())
    val screen: StateFlow<Screen> = mutableScreen.asStateFlow()
    private var work: Job? = null
    private var clock: Job? = null

    fun unlock() {
        if (mutableScreen.value !is Screen.Locked) return
        if (!world.hasScreenLock) {
            mutableScreen.value = Screen.Locked(Problem.NO_SCREEN_LOCK)
            return
        }
        mutableScreen.value = Screen.Working()
        work = scope.launch {
            var state = world.hello()
            if (state == RemoteState.Off) {
                mutableScreen.value = Screen.Working(isAsking = true)
                state = world.enroll()
            }
            if (state is RemoteState.Ready) state = world.open(state.nonce) ?: state
            show(state)
        }
    }

    /** Also when the person leaves the app. The Mac hears of it, if it can. */
    fun lock() {
        work?.cancel()
        clock?.cancel()
        val wasOpen = mutableScreen.value is Screen.Open
        mutableScreen.value = Screen.Locked()
        if (wasOpen) scope.launch { world.command(RemoteAction.CLOSE) }
    }

    fun press(action: RemoteAction, value: Int? = null) {
        val open = mutableScreen.value as? Screen.Open ?: return
        // Shown at once, and corrected when the Mac answers.
        mutableScreen.value = when (action) {
            RemoteAction.AWAKE -> open.copy(isAwake = true)
            RemoteAction.SLEEP -> open.copy(isAwake = false)
            RemoteAction.VOLUME -> open.copy(volume = value)
            else -> open
        }
        val earlier = work
        work = scope.launch {
            // One after the other, so that the last one counts.
            earlier?.join()
            show(world.command(action, value))
        }
    }

    private fun show(state: RemoteState) {
        clock?.cancel()
        mutableScreen.value = when (state) {
            is RemoteState.Open -> {
                count()
                Screen.Open(state.seconds, state.volume, state.isAwake)
            }
            is RemoteState.Ready -> Screen.Locked(Problem.NOT_UNLOCKED)
            RemoteState.Off, RemoteState.Refused -> Screen.Locked(Problem.REFUSED)
            RemoteState.Away -> Screen.Locked(Problem.AWAY)
            RemoteState.OldMac -> Screen.Locked(Problem.OLD_MAC)
        }
    }

    private fun count() {
        clock = scope.launch {
            while (true) {
                delay(1.seconds)
                mutableScreen.update { if (it is Screen.Open) it.copy(left = it.left - 1) else it }
                val left = (mutableScreen.value as? Screen.Open)?.left ?: return@launch
                if (left <= 0) return@launch lock()
            }
        }
    }
}
