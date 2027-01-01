package bringback.app

import android.content.ClipData
import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import androidx.core.content.IntentCompat
import bringback.link.FileSource
import java.io.ByteArrayInputStream
import java.io.FileNotFoundException
import java.io.InputStream
import java.time.Instant
import java.time.ZoneId
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.util.Locale

/** A file that another app lets us read. */
private class SharedFile(
    private val resolver: ContentResolver,
    override val uri: Uri,
    override val shareAction: String?
) : FileSource,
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
        named(if ('.' in given || ending == null) given else "$given.$ending")
    }

    /** Android's photo picker keeps the real name to itself and gives a number. A date says more. */
    private fun named(given: String): String {
        if (uri.authority != MediaStore.AUTHORITY || !given.substringBeforeLast('.').all { it.isDigit() }) return given
        val taken = runCatching {
            resolver.query(uri, arrayOf(MediaStore.MediaColumns.DATE_TAKEN), null, null, null)?.use {
                if (it.moveToFirst() && !it.isNull(0)) it.getLong(0) else null
            }
        }.getOrNull() ?: return given
        return nameByDate(given, mimeType, Instant.ofEpochMilli(taken).atZone(ZoneId.systemDefault()))
    }

    override fun open(): InputStream = resolver.openInputStream(uri) ?: throw FileNotFoundException()
}

/** Such as "Photo 2026-12-26 at 14.47.12.jpg". Sorted by name, they are in order. */
internal fun nameByDate(given: String, mimeType: String?, taken: ZonedDateTime): String {
    val kind = if (mimeType?.startsWith("video/") == true) "Video" else "Photo"
    val time = taken.format(DateTimeFormatter.ofPattern("yyyy-MM-dd 'at' HH.mm.ss", Locale.ROOT))
    val ending = given.substringAfterLast('.', "")
    return if (ending.isEmpty()) "$kind $time" else "$kind $time.$ending"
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
        return (listOfNotNull(single) + many + copied(intent.clipData)?.uris.orEmpty()).distinct()
            .filter { it.scheme == ContentResolver.SCHEME_CONTENT }
    }

    fun text(intent: Intent): String? =
        intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()?.ifBlank { null } ?: copied(intent.clipData)?.text

    class Copied(val uris: List<Uri>, val text: String?)

    /** A copied picture or file, or else copied text. Null if nothing useful was copied. */
    fun copied(clip: ClipData?): Copied? {
        val items = (0 until (clip?.itemCount ?: 0)).mapNotNull { clip?.getItemAt(it) }
        val uris = items.mapNotNull { it.uri }.filter { it.scheme == ContentResolver.SCHEME_CONTENT }.distinct()
        val text = items.mapNotNull { item ->
            item.text?.toString() ?: item.uri?.takeIf { it.scheme == "https" || it.scheme == "http" }?.toString()
        }.joinToString("\n").ifBlank { null }
        return if (uris.isEmpty() && text == null) null else Copied(uris, text)
    }

    fun open(context: Context, uris: List<Uri>, text: String?, shareAction: String? = null): List<FileSource> {
        val files = uris.map { SharedFile(context.contentResolver, it, shareAction) }
        // Many apps add a caption to a file. Only the file matters then.
        if (files.isNotEmpty() || text == null) return files
        return listOf(SharedText(context.getString(R.string.text_file_name), text))
    }
}
