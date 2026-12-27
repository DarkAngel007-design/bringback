package bringback.app

import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.net.Uri
import android.os.Environment
import android.os.StatFs
import android.provider.MediaStore
import android.webkit.MimeTypeMap
import androidx.core.net.toUri
import bringback.link.Shelf
import java.io.FileNotFoundException
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream

/**
 * Keeps files from the Mac in Downloads, in a folder of our own. Android needs no permission for that,
 * and hides a file from other apps until it is complete.
 */
class DownloadsShelf(context: Context) : Shelf {
    private val resolver = context.contentResolver
    private val downloads = MediaStore.Downloads.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
    private val folder = "${Environment.DIRECTORY_DOWNLOADS}/${context.getString(R.string.app_name)}"

    override fun create(name: String, mimeType: String): Shelf.Slot = guarded {
        val ending = name.substringAfterLast('.', "").lowercase()
        val values = ContentValues().apply {
            // Android gives a file that already exists a number: "photo (1).jpg".
            put(MediaStore.Downloads.DISPLAY_NAME, name)
            // What the ending says, or Android would add a second one: "photo.heic.jpg".
            put(
                MediaStore.Downloads.MIME_TYPE,
                MimeTypeMap.getSingleton().getMimeTypeFromExtension(ending) ?: "application/octet-stream"
            )
            put(MediaStore.Downloads.RELATIVE_PATH, folder)
            put(MediaStore.Downloads.IS_PENDING, 1)
        }
        val uri = resolver.insert(downloads, values) ?: throw IOException("Android made no room for the file")
        // Until someone writes to it, there is an entry and no file.
        Slot(uri).also { it.clear() }
    }

    override fun reopen(place: String): Shelf.Slot? = try {
        guarded { Slot(place.toUri()).also { it.size() } }
    } catch (_: IOException) {
        // The person may have deleted it.
        null
    }

    override fun freeSpace(): Long = StatFs(Environment.getExternalStorageDirectory().path).availableBytes

    /** Android says no in many ways. To whoever sends the file, they all mean the same. */
    private fun <T> guarded(action: () -> T): T = try {
        action()
    } catch (error: IllegalArgumentException) {
        throw IOException(error)
    } catch (error: IllegalStateException) {
        throw IOException(error)
    } catch (error: SecurityException) {
        throw IOException(error)
    }

    private inner class Slot(private val uri: Uri) : Shelf.Slot {
        // Only ever our own, whatever a damaged note may say.
        init {
            require(ContentUris.parseId(uri) >= 0 && uri.authority == MediaStore.AUTHORITY)
        }

        override val place: String get() = uri.toString()

        override fun size(): Long = guarded {
            resolver.openFileDescriptor(uri, "r")?.use { it.statSize } ?: throw FileNotFoundException()
        }

        override fun read(): InputStream = guarded { resolver.openInputStream(uri) ?: throw FileNotFoundException() }

        override fun append(): OutputStream = guarded {
            resolver.openOutputStream(uri, "wa") ?: throw FileNotFoundException()
        }

        override fun clear() = guarded {
            resolver.openOutputStream(uri, "wt")?.close() ?: throw FileNotFoundException()
        }

        override fun publish() = guarded {
            val values = ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 0) }
            if (resolver.update(uri, values, null, null) != 1) throw IOException("Android did not keep the file")
        }

        override fun delete() {
            guarded { resolver.delete(uri, null, null) }
        }
    }
}
