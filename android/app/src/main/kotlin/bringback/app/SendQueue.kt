package bringback.app

import android.net.Uri
import bringback.link.FileSource
import bringback.link.PreparedFile
import bringback.link.TransferException
import java.io.IOException
import java.util.concurrent.atomic.AtomicLong
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/** One file on its way to the Mac. */
data class Sending(
    val id: Long,
    val name: String,
    val state: State,
    /** Where the file is on the phone, to show what is in it. */
    val uri: Uri? = null,
    /** It is there, but the Mac is too old to open or transcribe it. */
    val isOnlySaved: Boolean = false
) {
    sealed interface State {
        data object Waiting : State

        data object Reading : State

        data object Looking : State

        data class Moving(val sent: Long, val total: Long) : State

        data object Done : State

        data class Failed(val problem: TransferException) : State
    }

    val isOver: Boolean get() = state is State.Done || state is State.Failed
}

/** A source that is a file on this phone. */
interface OnPhone {
    val uri: Uri
}

/** How far all of them are together, from 0 to 1. */
fun List<Sending>.progress(): Float {
    if (isEmpty()) return 0f
    val done = sumOf { file ->
        when (val state = file.state) {
            is Sending.State.Moving -> state.sent.toDouble() / maxOf(1, state.total)
            is Sending.State.Done -> 1.0
            else -> 0.0
        }
    }
    return (done / size).toFloat()
}

/** What a person sees of these files. It changes when a file is new, and when one of them could not be sent. */
fun List<Sending>.looks(): Set<Pair<Long, Boolean>> = map { it.id to (it.state is Sending.State.Failed) }.toSet()

/** Whether there is something that the person has not put away yet. */
fun List<Sending>.isNews(seen: Set<Pair<Long, Boolean>>): Boolean = !seen.containsAll(looks())

/** What the queue needs from the rest of the app. A test can stand in for it. */
interface Courier {
    suspend fun prepare(source: FileSource): PreparedFile

    suspend fun send(file: PreparedFile, progress: (Long) -> Unit)

    /** It was cancelled, so the Mac can throw away what it has of it. */
    suspend fun forget(file: PreparedFile)
}

/** Sends one file after the other, and says how far each one is. [arrived] is called once for each that is there. */
class SendQueue(
    private val scope: CoroutineScope,
    private val courier: Courier,
    private val arrived: (Sending) -> Unit = {}
) {
    private val mutableFiles = MutableStateFlow<List<Sending>>(emptyList())
    val files: StateFlow<List<Sending>> = mutableFiles.asStateFlow()

    private val waiting = ArrayDeque<Pair<Long, FileSource>>()
    private val ids = AtomicLong()
    private var work: Job? = null

    /** The one on its way. The Mac may have part of it. */
    private var moving: PreparedFile? = null

    /** Files that are over are cleared away when new ones come, so the list is always about now. */
    fun add(sources: List<FileSource>) {
        if (sources.isEmpty()) return
        val added = sources.map { ids.incrementAndGet() to it }
        mutableFiles.update { old ->
            val kept = if (old.all { it.isOver }) emptyList() else old
            kept +
                added.map { (id, source) -> Sending(id, source.name, Sending.State.Waiting, (source as? OnPhone)?.uri) }
        }
        waiting += added
        if (work?.isActive != true) work = scope.launch { sendAll() }
    }

    /** Stops and forgets everything that has not arrived. */
    fun stop() {
        val stopped = work
        val half = moving
        stopped?.cancel()
        work = null
        moving = null
        waiting.clear()
        mutableFiles.value = emptyList()
        if (half == null) return
        scope.launch {
            // Not before the bytes have stopped, or they could come after it.
            stopped?.join()
            try {
                courier.forget(half)
            } catch (_: IOException) {
                // The Mac throws it away by itself after some days.
            }
        }
    }

    private suspend fun sendAll() {
        while (true) {
            val (id, source) = waiting.removeFirstOrNull() ?: return
            val end = try {
                set(id, Sending.State.Reading)
                val file = courier.prepare(source)
                set(id, Sending.State.Looking)
                moving = file
                var shown = -1L
                courier.send(file) { sent ->
                    // At most once per percent. The screen cannot show more than that.
                    val percent = if (file.size == 0L) 100 else sent * 100 / file.size
                    if (percent != shown) {
                        shown = percent
                        set(id, Sending.State.Moving(sent, file.size))
                    }
                }
                if (file.isOnlySaved) change(id) { it.copy(isOnlySaved = true) }
                Sending.State.Done
            } catch (error: TransferException) {
                Sending.State.Failed(error)
            } catch (_: IOException) {
                // This phone's own key, or the note about the Mac, could not be read.
                Sending.State.Failed(TransferException.Unreachable())
            }
            moving = null
            set(id, end)
            if (end is Sending.State.Done) mutableFiles.value.firstOrNull { it.id == id }?.let(arrived)
        }
    }

    private fun set(id: Long, state: Sending.State) = change(id) { it.copy(state = state) }

    private fun change(id: Long, how: (Sending) -> Sending) =
        mutableFiles.update { files -> files.map { if (it.id == id) how(it) else it } }
}
