package bringback.app

import bringback.link.LiveLine
import bringback.link.MacAddress
import kotlin.time.Duration
import kotlin.time.Duration.Companion.minutes
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/** What staying connected needs from the rest of the app. A test can stand in for it. */
interface Line {
    /** Looks for the Mac. [isThorough] also searches the whole Wi-Fi, which takes longer. */
    suspend fun find(isThorough: Boolean): MacAddress?

    /** Returns when the line has ended. [opened] is called once the Mac has let us in. */
    suspend fun hold(address: MacAddress, opened: () -> Unit): LiveLine.End

    /** Whether the Mac can be reached in a better way than [address] by now, and nobody would mind a short break. */
    suspend fun hasBetter(address: MacAddress, isThorough: Boolean): Boolean = false

    /** Ends the line that is held right now. */
    fun hangUp() = Unit
}

/**
 * Keeps the line to the Mac open, and opens it again whenever it breaks. See decision 048.
 *
 * While the Mac is away, it asks less and less often, so an evening without the Mac costs no battery.
 */
class StayConnected(private val line: Line, private val pauses: List<Duration> = usualPauses) {
    sealed interface State {
        data object Looking : State

        data class Here(val address: MacAddress) : State

        data object Away : State

        /** The Mac is there, but something keeps us apart that only the person can solve. */
        data class Trouble(val why: LiveLine.End) : State
    }

    private val mutableState = MutableStateFlow<State>(State.Looking)
    val state: StateFlow<State> = mutableState.asStateFlow()

    /** Where the Mac is, as long as the line is open. */
    val address: MacAddress? get() = (state.value as? State.Here)?.address

    private val nudges = Channel<Unit>(Channel.CONFLATED)

    /** Something changed, such as the Wi-Fi, or the person opened the app. Look again now. */
    fun nudge() {
        nudges.trySend(Unit)
    }

    /** Runs until it is cancelled. */
    suspend fun run() {
        try {
            var round = 0
            while (true) {
                if (round == 0) mutableState.value = State.Looking
                val address = line.find(isThorough = round < THOROUGH_ROUNDS)
                val end = address?.let {
                    coroutineScope {
                        val looking = launch { goToBetter(it) }
                        line.hold(it) {
                            round = 0
                            mutableState.value = State.Here(it)
                        }.also { looking.cancel() }
                    }
                }
                mutableState.value =
                    if (end == null || end == LiveLine.End.LOST) State.Away else State.Trouble(end)
                val wasNudged = withTimeoutOrNull(pauses[minOf(round, pauses.size - 1)]) { nudges.receive() } != null
                round = if (wasNudged) 0 else round + 1
            }
        } finally {
            mutableState.value = State.Away
        }
    }

    /**
     * After a restart of the Mac, the long way over the internet often answers first. At home, that would be slower
     * for as long as the line holds, and so this phone goes on looking for the short one.
     */
    private suspend fun goToBetter(address: MacAddress) {
        var look = 0
        while (true) {
            delay(looks[minOf(look, looks.size - 1)])
            // Once with a search over the whole Wi-Fi, because the Mac may have a new address there.
            if (line.hasBetter(address, isThorough = look == THOROUGH_LOOK)) break
            look++
        }
        nudge()
        line.hangUp()
    }

    private companion object {
        val looks = listOf(3.seconds, 10.seconds, 30.seconds, 2.minutes)
        const val THOROUGH_LOOK = 2
        val usualPauses = listOf(1.seconds, 3.seconds, 10.seconds, 30.seconds, 1.minutes, 2.minutes, 5.minutes)

        /** A search over the whole Wi-Fi keeps its radio busy, so it is only for the first tries. */
        const val THOROUGH_ROUNDS = 3
    }
}
