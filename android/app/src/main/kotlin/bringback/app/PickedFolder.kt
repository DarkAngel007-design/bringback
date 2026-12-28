package bringback.app

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Environment
import android.os.StatFs
import android.os.storage.StorageManager
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import androidx.core.content.edit
import androidx.core.net.toUri
import bringback.link.Shelf
import java.io.FileNotFoundException
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.util.UUID
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** Folders on this phone and on its memory card. Others, such as a cloud, cannot continue a file. */
private const val STORAGE = "com.android.externalstorage.documents"
private const val BOTH = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION

/** Such as "Movies › Trips" for "primary:Movies/Trips", or null for something without a name. */
fun folderName(id: String): String? = id.substringAfter(':', "").ifEmpty { null }?.replace("/", " › ")

/**
 * The folder that the person has picked for files from the Mac, or null for Downloads.
 *
 * An app may write to other folders only after the person has picked them in Android's own picker. Android
 * remembers that permission until the app is removed.
 */
class PickedFolder(context: Context) {
    private val resolver = context.contentResolver
    private val saved = context.getSharedPreferences("folder", Context.MODE_PRIVATE)
    private val mutableTree = MutableStateFlow(saved.getString(KEY, null)?.toUri())
    val tree: StateFlow<Uri?> = mutableTree.asStateFlow()

    val name: String? get() = tree.value?.let { folderName(DocumentsContract.getTreeDocumentId(it)) }

    /**
     * Uses this folder from now on, or Downloads again. Returns false for a folder that this phone cannot use.
     * The permission for an earlier one stays, or its files could not be opened from the history any more.
     */
    fun pick(new: Uri?): Boolean {
        if (new != null) {
            if (new.authority != STORAGE) return false
            try {
                resolver.takePersistableUriPermission(new, BOTH)
            } catch (_: SecurityException) {
                return false
            }
        }
        saved.edit { if (new == null) remove(KEY) else putString(KEY, "$new") }
        mutableTree.value = new
        return true
    }

    /** False if the folder was deleted, or if its memory card is not in the phone. Not for the main thread. */
    fun isThere(): Boolean {
        val folder = tree.value?.asFolder() ?: return false
        return try {
            resolver.query(folder, arrayOf(Document.COLUMN_FLAGS), null, null, null)?.use {
                it.moveToFirst() && it.getInt(0) and Document.FLAG_DIR_SUPPORTS_CREATE != 0
            } ?: false
        } catch (_: RuntimeException) {
            // Android says this in many ways: no permission, no such folder, no such card.
            false
        }
    }

    private companion object {
        const val KEY = "tree"
    }
}

private fun Uri.asFolder(): Uri =
    DocumentsContract.buildDocumentUriUsingTree(this, DocumentsContract.getTreeDocumentId(this))

/**
 * Keeps files from the Mac in the folder that the person has picked. Until a file is complete, it has a hidden
 * name there, because Android cannot hide it from other apps in any other way.
 */
class PickedShelf(context: Context, private val picked: PickedFolder) : Shelf {
    private val resolver = context.contentResolver
    private val storage = context.getSystemService(StorageManager::class.java)

    override fun create(name: String, mimeType: String): Shelf.Slot = guarded {
        val folder = picked.tree.value?.asFolder() ?: throw FileNotFoundException()
        val hidden = ".bringback-${UUID.randomUUID()}"
        val file = DocumentsContract.createDocument(resolver, folder, "application/octet-stream", hidden)
            ?: throw IOException("Android made no room for the file")
        Slot(file, name)
    }

    override fun reopen(place: String): Shelf.Slot? = try {
        guarded {
            val uri = place.toUri()
            val name = uri.fragment ?: throw FileNotFoundException()
            require(uri.authority == STORAGE)
            Slot(uri.buildUpon().fragment(null).build(), name).also { it.size() }
        }
    } catch (_: IOException) {
        null
    }

    override fun freeSpace(): Long {
        val volume = picked.tree.value?.let(DocumentsContract::getTreeDocumentId)?.substringBefore(':')
        val card = storage.storageVolumes.firstOrNull { it.uuid != null && it.uuid.equals(volume, ignoreCase = true) }
        return StatFs((card?.directory ?: Environment.getExternalStorageDirectory()).path).availableBytes
    }

    /** [name] is what it is called once it is complete. */
    private inner class Slot(private var uri: Uri, private val name: String) : Shelf.Slot {
        private var isHidden = true

        // The name has to survive a restart as well.
        override val place: String
            get() = if (isHidden) "${uri.buildUpon().fragment(name).build()}" else "$uri"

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

        /** Android gives a file that already exists a number: "photo (1).jpg". */
        override fun publish() = guarded {
            uri = DocumentsContract.renameDocument(resolver, uri, name)
                ?: throw IOException("Android kept the old name")
            isHidden = false
        }

        override fun delete() {
            guarded { DocumentsContract.deleteDocument(resolver, uri) }
        }
    }
}

/** Uses the picked folder while it [isPicked], and the usual one otherwise or if the other takes nothing. */
class EitherShelf(private val usual: Shelf, private val picked: Shelf, private val isPicked: () -> Boolean) : Shelf {
    override fun create(name: String, mimeType: String): Shelf.Slot {
        if (isPicked()) {
            try {
                return picked.create(name, mimeType)
            } catch (_: IOException) {
                // Better in the usual place than not at all. The history says where each file is.
            }
        }
        return usual.create(name, mimeType)
    }

    // A file continues where it began, also if the person has picked another folder meanwhile.
    override fun reopen(place: String): Shelf.Slot? = usual.reopen(place) ?: picked.reopen(place)

    override fun freeSpace(): Long = (if (isPicked()) picked else usual).freeSpace()
}

/** Android says no in many ways. To whoever sends the file, they all mean the same. */
internal fun <T> guarded(action: () -> T): T = try {
    action()
} catch (error: IllegalArgumentException) {
    throw IOException(error)
} catch (error: IllegalStateException) {
    throw IOException(error)
} catch (error: SecurityException) {
    throw IOException(error)
}
