package bringback.app

import android.content.ContentResolver
import android.content.Context
import android.graphics.ImageDecoder
import android.net.Uri
import android.util.LruCache
import android.util.Size
import androidx.compose.animation.Crossfade
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import java.io.IOException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** Small pictures of files. Kept for a while, because we may only read a shared file until it is sent. */
object Pictures {
    private const val SIDE = 320
    private val known = LruCache<Uri, ImageBitmap>(60)

    fun known(uri: Uri?): ImageBitmap? = uri?.let(known::get)

    suspend fun load(context: Context, uri: Uri): ImageBitmap? = withContext(Dispatchers.IO) {
        known.get(uri) ?: (fromOtherApp(context, uri) ?: fromPicture(context, uri))?.also { known.put(uri, it) }
    }

    private fun fromOtherApp(context: Context, uri: Uri): ImageBitmap? = quietly {
        context.contentResolver.loadThumbnail(uri, Size(SIDE, SIDE), null).asImageBitmap()
    }

    private fun fromPicture(context: Context, uri: Uri): ImageBitmap? = quietly {
        // The files of this app are always pictures.
        val isOurs = uri.scheme == ContentResolver.SCHEME_FILE
        if (!isOurs && context.contentResolver.getType(uri)?.startsWith("image/") != true) return@quietly null
        ImageDecoder.decodeBitmap(ImageDecoder.createSource(context.contentResolver, uri)) { decoder, info, _ ->
            decoder.setTargetSampleSize(maxOf(1, minOf(info.size.width, info.size.height) / SIDE))
        }.asImageBitmap()
    }

    /** No picture is no problem. The ending of the name is shown then. */
    private fun quietly(load: () -> ImageBitmap?): ImageBitmap? = try {
        load()
    } catch (_: IOException) {
        null
    } catch (_: SecurityException) {
        null
    } catch (_: IllegalArgumentException) {
        null
    } catch (_: UnsupportedOperationException) {
        null
    }
}

/** The one that stands for all of them: the last with a picture, if there is one. */
fun List<Sending>.cover(): Sending = lastOrNull { Pictures.known(it.uri) != null } ?: last()

/** What is in the file, with a small mark that says how it is going. */
@Composable
fun Thumbnail(file: Sending, side: Dp, modifier: Modifier = Modifier) {
    val shape = RoundedCornerShape(side * 0.29f)
    Box(modifier.size(side)) {
        Box(Modifier.fillMaxSize().clip(shape), contentAlignment = Alignment.Center) {
            FilePicture(file.name, file.uri, Modifier.fillMaxSize())
            val state = file.state
            if (state is Sending.State.Moving) {
                Box(
                    Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.35f)),
                    contentAlignment = Alignment.Center
                ) {
                    CircularProgressIndicator(
                        progress = { state.sent.toFloat() / maxOf(1, state.total) },
                        modifier = Modifier.size(side * 0.5f),
                        color = Color.White,
                        trackColor = Color.White.copy(alpha = 0.3f),
                        strokeWidth = 3.dp
                    )
                }
            }
        }
        val corner = Modifier.align(Alignment.BottomEnd).offset(5.dp, 5.dp).size(side * 0.36f)
        if (file.state is Sending.State.Done) Check(corner)
        if (file.state is Sending.State.Failed) Trouble(corner)
    }
}

/** What is in the file, or else what kind of file it is. */
@Composable
fun FilePicture(name: String, uri: Uri?, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val picture by produceState(Pictures.known(uri), uri) {
        value = Pictures.known(uri) ?: uri?.let { Pictures.load(context, it) }
    }
    BoxWithConstraints(modifier.background(MaterialTheme.colorScheme.primaryContainer)) {
        val isLarge = maxWidth > 100.dp
        Crossfade(picture, label = "picture") { image ->
            if (image == null) {
                Ending(name, isLarge)
            } else {
                Image(image, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
            }
        }
    }
}

/** Such as PDF or ZIP, for files without a picture. */
@Composable
private fun Ending(name: String, isLarge: Boolean) {
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        Text(
            name.substringAfterLast('.', "").uppercase().take(4).ifEmpty { "•" },
            color = MaterialTheme.colorScheme.onPrimaryContainer,
            style = if (isLarge) MaterialTheme.typography.displaySmall else MaterialTheme.typography.labelLarge,
            maxLines = 1
        )
    }
}

/** A tick on a small wave. [progress] draws it from its start to its end. */
@Composable
fun Check(modifier: Modifier = Modifier, progress: () -> Float = { 1f }) {
    val ink = MaterialTheme.colorScheme.onTertiary
    Canvas(modifier.background(MaterialTheme.colorScheme.tertiary, SmallWaves)) {
        val start = Offset(size.width * 0.3f, size.height * 0.52f)
        val turn = Offset(size.width * 0.44f, size.height * 0.66f)
        val end = Offset(size.width * 0.71f, size.height * 0.37f)
        val thick = size.minDimension * 0.1f
        val shown = progress().coerceIn(0f, 1f)
        fun between(from: Offset, to: Offset, share: Float) = from + (to - from) * share
        if (shown > 0f) drawLine(ink, start, between(start, turn, (shown * 3).coerceAtMost(1f)), thick, StrokeCap.Round)
        if (shown > 0.34f) drawLine(ink, turn, between(turn, end, (shown - 0.34f) / 0.66f), thick, StrokeCap.Round)
    }
}

/** An exclamation mark, for a file that was not sent. */
@Composable
fun Trouble(modifier: Modifier = Modifier) {
    val ink = MaterialTheme.colorScheme.background
    Canvas(modifier.background(MaterialTheme.colorScheme.error, SmallWaves)) {
        val thick = size.width * 0.11f
        val center = size.width / 2
        drawLine(ink, Offset(center, size.height * 0.29f), Offset(center, size.height * 0.54f), thick, StrokeCap.Round)
        drawCircle(ink, thick * 0.6f, Offset(center, size.height * 0.71f))
    }
}
