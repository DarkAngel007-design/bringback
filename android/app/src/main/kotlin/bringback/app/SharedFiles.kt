package bringback.app

import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import androidx.core.content.IntentCompat
import bringback.link.FileSource
import java.io.ByteArrayInputStream
import java.io.FileNotFoundException
import java.io.InputStream

/** A file that another app lets us read. */
private class SharedFile(private val resolver: ContentResolver, override val uri: Uri) :
    FileSource,
    OnPhone {
    override val mimeType: String? = runCatching { resolver.getType(uri) }.getOrNull()

    override val name: String = run {
        val given = runCatching {
            resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
                if (it.moveToFirst()) it.getString(0) else null
            }
        }.getOrNull() ?: uri.lastPathSegment?.substringAfterLast('/') ?: "file"
        // Without an ending, the Mac would not know which app opens the file.
        val ending = MimeTypeMap.getSingleton().getExtensionFromMimeType(mimeType)
        if ('.' in given || ending == null) given else "$given.$ending"
    }

    override fun open(): InputStream = resolver.openInputStream(uri) ?: throw FileNotFoundException()
}

/** Text or a link that was shared without a file. */
private class SharedText(override val name: String, private val text: String) : FileSource {
    override val mimeType = "text/plain"

    override fun open(): InputStream = ByteArrayInputStream(text.encodeToByteArray())
}

object SharedFiles {
    /** What another app handed over with Share, or what the person picked in ours. */
    fun uris(intent: Intent): List<Uri> {
        val single = IntentCompat.getParcelableExtra(intent, Intent.EXTRA_STREAM, Uri::class.java)
        val many = runCatching {
            IntentCompat.getParcelableArrayListExtra(intent, Intent.EXTRA_STREAM, Uri::class.java)
        }.getOrNull().orEmpty()
        // A plain path could point into our own private folder, and we would send it for the other app.
        return (listOfNotNull(single) + many).distinct().filter { it.scheme == ContentResolver.SCHEME_CONTENT }
    }

    fun text(intent: Intent): String? = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()?.ifBlank { null }

    fun open(context: Context, uris: List<Uri>, text: String?): List<FileSource> {
        val files = uris.map { SharedFile(context.contentResolver, it) }
        // Many apps add a caption to a file. Only the file matters then.
        if (files.isNotEmpty() || text == null) return files
        return listOf(SharedText(context.getString(R.string.text_file_name), text))
    }
}
