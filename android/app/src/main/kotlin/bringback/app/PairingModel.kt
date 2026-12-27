package bringback.app

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import bringback.link.PairingException
import bringback.link.PairingOffer
import java.io.IOException
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch

/** What pairing needs from the rest of the app. A test can stand in for all of it. */
interface PairingWorld {
    /** Each time the person has unpaired on the Mac. */
    val partings: Flow<Unit>

    suspend fun load(): PairedMac?

    suspend fun save(mac: PairedMac)

    suspend fun forget()

    /** Sends the secret and returns the digits, with a way to wait for the person at the Mac. */
    suspend fun start(offer: PairingOffer): Attempt

    interface Attempt {
        val code: String
        val mac: PairedMac

        suspend fun waitForMac()
    }
}

/** Decides what the app shows. The screens only draw it. */
class PairingModel(private val world: PairingWorld) : ViewModel() {
    sealed interface Screen {
        data object Loading : Screen

        data object Welcome : Screen

        /** Like [Welcome], after the person has unpaired on the Mac. */
        data object Left : Screen

        /** [sawOtherCode] is true after a code that is not ours. */
        data class Scan(val sawOtherCode: Boolean = false) : Screen

        data object Connecting : Screen

        data class Compare(val code: String) : Screen

        data object Paired : Screen

        data class Failed(val problem: Problem) : Screen
    }

    sealed interface Problem {
        data object Unreachable : Problem

        data object LocalNetwork : Problem

        data object WrongMac : Problem

        data object Interrupted : Problem

        data object OtherVersion : Problem

        data object NotSaved : Problem

        /** The Mac's own words. */
        data class Refused(val message: String, val nextStep: String) : Problem
    }

    private val mutableScreen = MutableStateFlow<Screen>(Screen.Loading)
    val screen: StateFlow<Screen> = mutableScreen.asStateFlow()
    private var attempt: Job? = null

    init {
        viewModelScope.launch {
            mutableScreen.value = try {
                if (world.load() == null) Screen.Welcome else Screen.Paired
            } catch (_: IOException) {
                Screen.Failed(Problem.NotSaved)
            }
        }
    }

    init {
        viewModelScope.launch {
            // A new pairing that is under way goes on.
            world.partings.collect { mutableScreen.compareAndSet(Screen.Paired, Screen.Left) }
        }
    }

    fun scan() {
        attempt?.cancel()
        mutableScreen.value = Screen.Scan()
    }

    /** The person said no to the permission for the local network. */
    fun localNetworkDenied() {
        mutableScreen.value = Screen.Failed(Problem.LocalNetwork)
    }

    fun back() {
        attempt?.cancel()
        mutableScreen.value = Screen.Welcome
    }

    /** The camera reads the same code many times a second. Only the first one counts. */
    fun scanned(text: String) {
        if (mutableScreen.value !is Screen.Scan) return
        when (val scan = PairingOffer.read(text)) {
            is PairingOffer.Scan.Offer -> pair(scan.offer)
            PairingOffer.Scan.OtherVersion -> mutableScreen.value = Screen.Failed(Problem.OtherVersion)
            PairingOffer.Scan.SomethingElse -> mutableScreen.value = Screen.Scan(sawOtherCode = true)
        }
    }

    private fun pair(offer: PairingOffer) {
        mutableScreen.value = Screen.Connecting
        attempt = viewModelScope.launch {
            mutableScreen.value = try {
                val started = world.start(offer)
                mutableScreen.value = Screen.Compare(started.code)
                started.waitForMac()
                world.save(started.mac)
                Screen.Paired
            } catch (error: PairingException) {
                Screen.Failed(problem(error))
            } catch (_: IOException) {
                Screen.Failed(Problem.NotSaved)
            }
        }
    }

    fun unpair() {
        viewModelScope.launch {
            world.forget()
            mutableScreen.value = Screen.Welcome
        }
    }

    private fun problem(error: PairingException): Problem = when (error) {
        is PairingException.Refused -> Problem.Refused(error.message, error.nextStep)
        is PairingException.Unreachable -> Problem.Unreachable
        is PairingException.WrongMac -> Problem.WrongMac
        is PairingException.Interrupted -> Problem.Interrupted
    }
}
