package bringback.app

import bringback.link.FileSource
import bringback.link.PreparedFile
import bringback.link.TransferException
import java.util.concurrent.atomic.AtomicLong
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/** One file on its way to the Mac. */
data class Sending(val id: Long, val name: String, val state: State) {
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

/** What the queue needs from the rest of the app. A test can stand in for it. */
interface Courier {
    suspend fun prepare(source: FileSource): PreparedFile

    suspend fun send(file: PreparedFile, progress: (Long) -> Unit)
}

/** Sends one file after the other, and says how far each one is. */
class SendQueue(private val scope: CoroutineScope, private val courier: Courier) {
    private val mutableFiles = MutableStateFlow<List<Sending>>(emptyList())
    val files: StateFlow<List<Sending>> = mutableFiles.asStateFlow()

    private val waiting = ArrayDeque<Pair<Long, FileSource>>()
    private val ids = AtomicLong()
    private var work: Job? = null

    /** Files that are over are cleared away when new ones come, so the list is always about now. */
    fun add(sources: List<FileSource>) {
        if (sources.isEmpty()) return
        val added = sources.map { ids.incrementAndGet() to it }
        mutableFiles.update { old ->
            val kept = if (old.all { it.isOver }) emptyList() else old
            kept + added.map { (id, source) -> Sending(id, source.name, Sending.State.Waiting) }
        }
        waiting += added
        if (work?.isActive != true) work = scope.launch { sendAll() }
    }

    /** Stops and forgets everything that has not arrived. */
    fun stop() {
        work?.cancel()
        work = null
        waiting.clear()
        mutableFiles.value = emptyList()
    }

    private suspend fun sendAll() {
        while (true) {
            val (id, source) = waiting.removeFirstOrNull() ?: return
            val end = try {
                set(id, Sending.State.Reading)
                val file = courier.prepare(source)
                set(id, Sending.State.Looking)
                var shown = -1L
                courier.send(file) { sent ->
                    // At most once per percent. The screen cannot show more than that.
                    val percent = if (file.size == 0L) 100 else sent * 100 / file.size
                    if (percent != shown) {
                        shown = percent
                        set(id, Sending.State.Moving(sent, file.size))
                    }
                }
                Sending.State.Done
            } catch (error: TransferException) {
                Sending.State.Failed(error)
            }
            set(id, end)
        }
    }

    private fun set(id: Long, state: Sending.State) =
        mutableFiles.update { files -> files.map { if (it.id == id) it.copy(state = state) else it } }
}
