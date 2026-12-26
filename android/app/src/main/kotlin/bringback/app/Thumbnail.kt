package bringback.app

import android.content.Context
import android.graphics.ImageDecoder
import android.net.Uri
import android.util.LruCache
import android.util.Size
import androidx.compose.animation.Crossfade
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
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
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import java.io.IOException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** Small pictures of files. Kept for a while, because we may only read a shared file until it is sent. */
private object Pictures {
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
        if (context.contentResolver.getType(uri)?.startsWith("image/") != true) return@quietly null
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

/** What is in the file, with a small mark that says how it is going. */
@Composable
fun Thumbnail(file: Sending, side: Dp, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val picture by produceState(Pictures.known(file.uri), file.uri) {
        if (value == null) value = file.uri?.let { Pictures.load(context, it) }
    }
    Box(modifier.size(side)) {
        Box(
            Modifier.fillMaxSize()
                .clip(RoundedCornerShape(side / 5))
                .background(MaterialTheme.colorScheme.primaryContainer),
            contentAlignment = Alignment.Center
        ) {
            Crossfade(picture, label = "picture") { image ->
                if (image == null) {
                    Ending(file.name)
                } else {
                    Image(image, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                }
            }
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
        Box(
            Modifier.fillMaxSize().border(1.dp, MaterialTheme.colorScheme.outlineVariant, RoundedCornerShape(side / 5))
        )
        val corner = Modifier.align(Alignment.BottomEnd).offset(5.dp, 5.dp).size(side * 0.36f)
        if (file.state is Sending.State.Done) Check(corner)
        if (file.state is Sending.State.Failed) Trouble(corner)
    }
}

/** Such as PDF or ZIP, for files without a picture. */
@Composable
private fun Ending(name: String) {
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        Text(
            name.substringAfterLast('.', "").uppercase().take(4).ifEmpty { "•" },
            color = MaterialTheme.colorScheme.onPrimaryContainer,
            style = MaterialTheme.typography.labelMedium,
            fontWeight = FontWeight.Bold,
            maxLines = 1
        )
    }
}

/** A white tick on green. [progress] draws it from its start to its end. */
@Composable
fun Check(modifier: Modifier = Modifier, progress: () -> Float = { 1f }) {
    val fill = MaterialTheme.colorScheme.tertiary
    val ink = MaterialTheme.colorScheme.onTertiary
    val edge = MaterialTheme.colorScheme.surfaceContainerLow
    Canvas(modifier.background(edge, CircleShape).padding(2.dp)) {
        drawCircle(fill)
        val start = Offset(size.width * 0.29f, size.height * 0.52f)
        val turn = Offset(size.width * 0.44f, size.height * 0.67f)
        val end = Offset(size.width * 0.72f, size.height * 0.36f)
        val thick = size.minDimension * 0.1f
        val shown = progress().coerceIn(0f, 1f)
        fun between(from: Offset, to: Offset, share: Float) = from + (to - from) * share
        if (shown > 0f) drawLine(ink, start, between(start, turn, (shown * 3).coerceAtMost(1f)), thick, StrokeCap.Round)
        if (shown > 0.34f) drawLine(ink, turn, between(turn, end, (shown - 0.34f) / 0.66f), thick, StrokeCap.Round)
    }
}

@Composable
private fun Trouble(modifier: Modifier) {
    val fill = MaterialTheme.colorScheme.error
    val edge = MaterialTheme.colorScheme.surfaceContainerLow
    Canvas(modifier.background(edge, CircleShape).padding(2.dp)) {
        drawCircle(fill)
        val thick = size.width * 0.12f
        val center = size.width / 2
        drawLine(edge, Offset(center, size.height * 0.27f), Offset(center, size.height * 0.55f), thick, StrokeCap.Round)
        drawCircle(edge, thick * 0.62f, Offset(center, size.height * 0.74f))
    }
}
