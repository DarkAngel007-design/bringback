package bringback.app

import java.io.File
import java.io.IOException
import java.net.URLDecoder
import java.net.URLEncoder
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** A file that was sent or received, and when, in milliseconds since 1970. */
data class Past(
    val id: String,
    val way: Way,
    val name: String,
    val at: Long,
    val mimeType: String? = null,
    /** Where a received file is on this phone. */
    val uri: String? = null
) {
    enum class Way { SENT, RECEIVED }
}

/** The same order, in days. */
fun List<Past>.byDay(zone: ZoneId): Map<LocalDate, List<Past>> =
    groupBy { Instant.ofEpochMilli(it.at).atZone(zone).toLocalDate() }

/**
 * Remembers what went back and forth, also after the app was closed. It stays in [folder], which
 * only this app can read and which is never backed up. It holds names, times and small pictures.
 *
 * One line for each file, so a new one is only added at the end, and a damaged line harms no other.
 */
class History(private val folder: File, private val trouble: (IOException) -> Unit = {}) {
    private val file = File(folder, "list")
    private val mutableAll = MutableStateFlow<List<Past>>(emptyList())
    private var isLoaded = false

    /** The newest comes first. Empty until [load]. */
    val all: StateFlow<List<Past>> = mutableAll.asStateFlow()

    @Synchronized
    fun load() {
        if (isLoaded) return
        isLoaded = true
        quietly { if (file.exists()) mutableAll.value = file.readLines().mapNotNull(::read).asReversed() }
    }

    /** [picture] is for what this app may not open again later, because it belongs to another app. */
    @Synchronized
    fun add(past: Past, picture: ByteArray? = null) {
        load()
        if (mutableAll.value.any { it.id == past.id }) return
        mutableAll.value = listOf(past) + mutableAll.value
        quietly {
            folder.mkdirs()
            picture?.let { pictureOf(past).writeBytes(it) }
            file.appendText(line(past) + "\n")
            if (mutableAll.value.size > MOST) shorten()
        }
    }

    /** Forgets all of it. The files themselves stay where they are. */
    @Synchronized
    fun clear() {
        isLoaded = true
        mutableAll.value = emptyList()
        quietly { if (folder.exists() && !folder.deleteRecursively()) throw IOException("The history is still there") }
    }

    /** It exists only for files that came with one. */
    fun pictureOf(past: Past) = File(folder, "${past.id}.jpg")

    private fun shorten() {
        val kept = mutableAll.value.take(KEPT)
        val new = File(folder, "list.new")
        new.writeText(kept.asReversed().joinToString("") { line(it) + "\n" })
        if (!new.renameTo(file)) throw IOException("Could not shorten the history")
        mutableAll.value.drop(KEPT).forEach { pictureOf(it).delete() }
        mutableAll.value = kept
    }

    private fun line(past: Past) = listOf(past.way.name, "${past.at}", past.id, past.mimeType, past.uri, past.name)
        .joinToString("\t") { URLEncoder.encode(it.orEmpty(), "UTF-8") }

    private fun read(line: String): Past? = try {
        val parts = line.split('\t').map { URLDecoder.decode(it, "UTF-8") }
        val way = Past.Way.entries.firstOrNull { it.name == parts[0] }
        val at = parts.getOrNull(1)?.toLongOrNull()
        if (parts.size != 6 || way == null || at == null) {
            null
        } else {
            Past(parts[2], way, parts[5], at, parts[3].ifEmpty { null }, parts[4].ifEmpty { null })
        }
    } catch (_: IllegalArgumentException) {
        null
    }

    /** Sending and receiving go on without a history. */
    private fun quietly(work: () -> Unit) = try {
        work()
    } catch (error: IOException) {
        trouble(error)
    }

    companion object {
        /** When it grows beyond this, only the newest [KEPT] stay. */
        const val MOST = 600
        const val KEPT = 500
    }
}
