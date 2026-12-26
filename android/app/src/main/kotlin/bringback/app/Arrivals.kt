package bringback.app

import android.net.Uri
import androidx.core.net.toUri
import bringback.link.Arrival
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update

/** A file from the Mac. [uri] is there once it has arrived. */
data class Arrived(
    val id: String,
    val name: String,
    val progress: Float = 1f,
    val mimeType: String? = null,
    val uri: Uri? = null
)

/** The latest files from the Mac, newest first. */
class Arrivals {
    private val mutableFiles = MutableStateFlow<List<Arrived>>(emptyList())
    val files: StateFlow<List<Arrived>> = mutableFiles.asStateFlow()

    /** Comes from several threads, one for each connection of the Mac. */
    fun take(arrival: Arrival) = mutableFiles.update { old ->
        val others = old.filter { it.id != arrival.id }
        when (arrival) {
            is Arrival.Coming -> {
                val file = Arrived(arrival.id, arrival.name, arrival.progress)
                if (others.size == old.size) listOf(file) + old else old.map { if (it.id == file.id) file else it }
            }
            is Arrival.Saved ->
                listOf(Arrived(arrival.id, arrival.name, 1f, arrival.mimeType, arrival.place.toUri())) + others
            is Arrival.Stopped -> others
        }.take(MOST)
    }

    /** The person has had time to see these. They are in the history from now on. */
    fun putAway(ids: Set<String>) = mutableFiles.update { files -> files.filter { it.uri == null || it.id !in ids } }

    fun forget() {
        mutableFiles.value = emptyList()
    }

    private companion object {
        const val MOST = 20
    }
}
