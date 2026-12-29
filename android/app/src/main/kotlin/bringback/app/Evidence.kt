package bringback.app

import android.content.ClipData
import android.content.ComponentName
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.net.Uri
import android.os.Environment
import android.provider.MediaStore
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import androidx.core.content.FileProvider
import androidx.core.graphics.createBitmap
import bringback.link.GuardAlert.What
import java.io.File
import java.io.IOException
import java.io.OutputStream
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.time.Duration.Companion.hours

/**
 * A photo of the watching Mac, for somebody else to look at, such as the police. Below the photo stands what happened
 * and when, so that it still says so after it was passed on. Nothing is written over the photo. See decision 087.
 */
class Evidence(private val context: Context) {
    private val shared = File(context.cacheDir, "shared")

    /** Hands the photo to whichever app the person picks. */
    @Throws(IOException::class)
    fun share(visit: Visit): Intent {
        tidy()
        // Before there is a file, or a damaged photo would leave an empty one.
        val page = page(visit)
        shared.mkdirs()
        val file = File(shared, "${fileName(visit.at)}.jpg")
        file.outputStream().use { page.write(it) }
        val uri = FileProvider.getUriForFile(context, "${context.packageName}.shared", file)
        val send = Intent(Intent.ACTION_SEND).setType(JPEG)
            .putExtra(Intent.EXTRA_STREAM, uri)
            .putExtra(Intent.EXTRA_SUBJECT, context.getString(visit.what.report()))
            .putExtra(Intent.EXTRA_TEXT, "${context.getString(visit.what.report())}\n${moment(visit.at)}")
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        // The share sheet shows the picture, and may read it only through this.
        send.clipData = ClipData.newUri(context.contentResolver, null, uri)
        // The Mac may be the one that was stolen.
        return Intent.createChooser(send, null)
            .putExtra(Intent.EXTRA_EXCLUDE_COMPONENTS, arrayOf(ComponentName(context, ShareActivity::class.java)))
    }

    /** Puts two pictures into the gallery: the one with the text, and the photo exactly as the Mac took it. */
    @Throws(IOException::class)
    fun save(visit: Visit) {
        val photo = visit.photo ?: throw IOException("There is no photo")
        val name = fileName(visit.at)
        val page = page(visit)
        val saved = mutableListOf<Uri>()
        try {
            saved += keep("$name.jpg") { page.write(it) }
            saved += keep("$name original.jpg") { out -> photo.inputStream().use { it.copyTo(out) } }
        } catch (error: IOException) {
            // Both or none, or the person would think that the original is safe too.
            saved.forEach { context.contentResolver.delete(it, null, null) }
            throw error
        }
    }

    /** What was shared an hour ago has arrived. With [all], the person wants nothing of it to stay. */
    fun tidy(all: Boolean = false) {
        val old = System.currentTimeMillis() - 1.hours.inWholeMilliseconds
        shared.listFiles().orEmpty().filter { all || it.lastModified() < old }.forEach(File::delete)
    }

    private fun keep(name: String, write: (OutputStream) -> Unit): Uri = guarded {
        val resolver = context.contentResolver
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, name)
            put(MediaStore.Images.Media.MIME_TYPE, JPEG)
            put(
                MediaStore.Images.Media.RELATIVE_PATH,
                "${Environment.DIRECTORY_PICTURES}/${context.getString(R.string.app_name)}"
            )
            put(MediaStore.Images.Media.IS_PENDING, 1)
        }
        val place = MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        val uri = resolver.insert(place, values) ?: throw IOException("Android made no room for the photo")
        var isDone = false
        try {
            (resolver.openOutputStream(uri) ?: throw IOException("Android did not open the photo")).use(write)
            val shown = ContentValues().apply { put(MediaStore.Images.Media.IS_PENDING, 0) }
            if (resolver.update(uri, shown, null, null) != 1) throw IOException("Android did not keep the photo")
            isDone = true
        } finally {
            if (!isDone) resolver.delete(uri, null, null)
        }
        uri
    }

    /** The whole photo, and the text on a strip below it. */
    private fun page(visit: Visit): Bitmap {
        val photo = visit.photo?.picture() ?: throw IOException("The photo is damaged")
        val width = maxOf(photo.width, NARROWEST)
        val height = photo.height * width / photo.width
        val margin = width * 0.04f
        val room = (width - 2 * margin).toInt()
        val source = context.getString(
            R.string.report_source,
            context.getString(R.string.app_name),
            BuildConfig.VERSION_NAME
        )
        val lines = listOf(
            text(context.getString(visit.what.report()), width * 0.038f, 700, Color.WHITE, room),
            text(moment(visit.at), width * 0.028f, 600, Color.WHITE, room),
            text(source, width * 0.021f, 400, QUIET, room)
        )
        val gap = margin * 0.35f
        val strip = 2 * margin + lines.sumOf { it.height } + gap * (lines.size - 1)
        val page = createBitmap(width, height + strip.toInt())
        val canvas = Canvas(page)
        canvas.drawColor(STRIP)
        canvas.drawBitmap(
            photo,
            null,
            RectF(0f, 0f, width.toFloat(), height.toFloat()),
            Paint(Paint.FILTER_BITMAP_FLAG)
        )
        canvas.translate(margin, height + margin)
        for (line in lines) {
            line.draw(canvas)
            canvas.translate(0f, line.height + gap)
        }
        return page
    }

    private fun text(text: String, size: Float, weight: Int, color: Int, room: Int): StaticLayout {
        val paint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            typeface = context.resources.getFont(R.font.outfit)
            fontVariationSettings = "'wght' $weight"
            textSize = size
            this.color = color
        }
        return StaticLayout.Builder.obtain(text, 0, text.length, paint, room)
            .setAlignment(Layout.Alignment.ALIGN_NORMAL)
            .setIncludePad(false)
            .build()
    }

    private fun Bitmap.write(out: OutputStream) {
        if (!compress(Bitmap.CompressFormat.JPEG, 95, out)) throw IOException("The picture could not be written")
    }

    companion object {
        private const val JPEG = "image/jpeg"

        /** Smaller, the text would be hard to read. */
        private const val NARROWEST = 1280
        private const val STRIP = 0xFF12121C.toInt()
        private const val QUIET = 0xFFD0D1E2.toInt()

        /** To the second and with the time zone, because whoever reads it may be somewhere else. */
        fun moment(at: Long, zone: ZoneId = ZoneId.systemDefault()): String =
            DateTimeFormatter.ofPattern("EEEE, d MMMM yyyy, HH:mm:ss '(UTC'xxx')'", Locale.ENGLISH)
                .format(Instant.ofEpochMilli(at).atZone(zone))

        /** Sorts by time in every list of files. */
        fun fileName(at: Long, zone: ZoneId = ZoneId.systemDefault()): String =
            DateTimeFormatter.ofPattern("'Mac' yyyy-MM-dd HH.mm.ss", Locale.ENGLISH)
                .format(Instant.ofEpochMilli(at).atZone(zone))
    }
}

/** For somebody who does not know whose Mac it is. */
fun What.report(): Int = when (this) {
    What.TOUCHED -> R.string.report_touched
    What.WRONG_PASSWORD -> R.string.report_wrong_password
    What.UNPLUGGED -> R.string.report_unplugged
    What.LID_OPENED -> R.string.report_lid_opened
    What.LID_CLOSED -> R.string.report_lid_closed
    What.UNLOCKED -> R.string.report_unlocked
}
