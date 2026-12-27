package bringback.app

import bringback.link.GuardAlert
import bringback.link.GuardAlert.What
import java.io.File
import java.io.IOException
import kotlin.time.Duration.Companion.days
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** Somebody was at the Mac, [at] this time in milliseconds since 1970. Without a [photo], there was none. */
data class Visit(val id: String, val what: What, val at: Long, val photo: File?)

/**
 * Who was at the Mac while it was locked. The photos stay in [folder], which only this app can read and which is
 * never backed up, for 30 days. What there is to know about each is in the name of its file.
 */
class Alerts(private val folder: File, private val now: () -> Long = System::currentTimeMillis) {
    private val mutableAll = MutableStateFlow<List<Visit>>(emptyList())

    /** The newest comes first. Empty until [load]. */
    val all: StateFlow<List<Visit>> = mutableAll.asStateFlow()

    @Synchronized
    fun load() {
        val files = folder.listFiles().orEmpty()
        files.filter { (read(it)?.at ?: 0) < now() - LASTS }.forEach(File::delete)
        mutableAll.value = files.filter(File::exists)
            // Several can come from the same second. Then the last one to arrive is the newest.
            .sortedWith(compareByDescending<File> { read(it)?.at }.thenByDescending { it.lastModified() })
            .mapNotNull(::read)
    }

    /** Returns null if it could not be saved. The same one again changes nothing. */
    fun add(alert: GuardAlert): Visit? = add(alert.id, alert.what, alert.at, alert.photo)

    @Synchronized
    internal fun add(id: String, what: What, at: Long, photo: ByteArray?): Visit? {
        load()
        mutableAll.value.find { it.id == id }?.let { return it }
        val file = File(folder, "$at~${what.word}~$id.${if (photo == null) NONE else PHOTO}")
        try {
            folder.mkdirs()
            // Under another name first, so that half a photo never counts.
            val part = File(folder, "part")
            part.writeBytes(photo ?: ByteArray(0))
            if (!part.renameTo(file)) return null
        } catch (_: IOException) {
            return null
        }
        load()
        return mutableAll.value.find { it.id == id } ?: read(file)
    }

    @Synchronized
    fun clear() {
        folder.listFiles().orEmpty().forEach(File::delete)
        load()
    }

    private fun read(file: File): Visit? {
        val parts = file.nameWithoutExtension.split('~')
        val at = parts[0].toLongOrNull() ?: return null
        val what = What.entries.find { it.word == parts.getOrNull(1) } ?: return null
        return Visit(parts.getOrNull(2) ?: return null, what, at * 1000, file.takeIf { it.extension == PHOTO })
    }

    private companion object {
        val LASTS = 30.days.inWholeMilliseconds
        const val PHOTO = "jpg"
        const val NONE = "none"
    }
}

fun What.words(): Int = when (this) {
    What.TOUCHED -> R.string.alert_touched
    What.WRONG_PASSWORD -> R.string.alert_wrong_password
    What.UNPLUGGED -> R.string.alert_unplugged
    What.LID_OPENED -> R.string.alert_lid_opened
    What.LID_CLOSED -> R.string.alert_lid_closed
    What.UNLOCKED -> R.string.alert_unlocked
}
