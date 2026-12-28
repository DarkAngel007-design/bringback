package bringback.app

import android.content.Context
import android.graphics.Bitmap
import android.net.Uri
import android.util.Size
import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutLinearInEasing
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.VectorConverter
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.absoluteOffset
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.input.pointer.util.addPointerInputChange
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import bringback.link.LiveMessage
import java.io.ByteArrayOutputStream
import kotlin.math.roundToInt
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** How far up to slide before letting go sends it. */
private val FAR_ENOUGH = 190.dp

/** A quick flick is enough too, in dp per second. */
private const val FLICK = 1400f

/** From 0, still in place, to 1, far enough to let go. Down and sideways count for nothing. */
fun slidOut(up: Float, farEnough: Float): Float = (up / farEnough).coerceIn(0f, 1f)

/** Whether letting go here sends it. [speed] is upwards. */
fun isThrown(up: Float, speed: Float, farEnough: Float, flick: Float): Boolean =
    up >= farEnough || (speed > flick && up > farEnough * 0.15f)

/** Shows the Mac what the finger does. Without a line to the Mac, it just does nothing. */
private class Hand(private val say: (LiveMessage) -> Unit) {
    private var id: String? = null
    private var last = 0L

    fun take(name: String, count: Int, preview: ByteArray?) {
        id = LiveMessage.newDragId().also { say(LiveMessage.DragStart(it, name, count, preview)) }
    }

    fun move(across: Float, out: Float) {
        val id = id ?: return
        val now = System.nanoTime()
        // A screen shows no more than about this many pictures a second.
        if (now - last < 12_000_000) return
        last = now
        say(LiveMessage.DragMove(id, across.coerceIn(0f, 1f), out))
    }

    fun letGo(isDropped: Boolean) {
        id?.let { say(LiveMessage.DragEnd(it, isDropped)) }
        id = null
    }
}

/** What the person has picked, ready to be slid up to the Mac. There is a button for it too. */
@Composable
fun HoldPage(uris: List<Uri>, send: () -> Unit, cancel: () -> Unit) {
    val app = LocalContext.current.bringback
    val feel = LocalHapticFeedback.current
    val scope = rememberCoroutineScope()
    val farEnough = with(LocalDensity.current) { FAR_ENOUGH.toPx() }
    val flick = with(LocalDensity.current) { FLICK.dp.toPx() }
    val width = LocalWindowInfo.current.containerSize.width.toFloat()
    val name by produceState("", uris) {
        value = withContext(Dispatchers.IO) { SharedFiles.open(app, uris.take(1), null).first().name }
    }
    val preview by produceState<ByteArray?>(null, uris) {
        value = withContext(Dispatchers.IO) { smallJpeg(app, uris.first()) }
    }
    val place = remember { Animatable(Offset.Zero, Offset.VectorConverter) }
    val hand = remember { Hand { app.line?.say(it) } }
    var isGone by remember { mutableStateOf(false) }
    var isReady by remember { mutableStateOf(false) }
    var isHeld by remember { mutableStateOf(false) }
    var bursts by remember { mutableIntStateOf(0) }
    // In the hand, it comes a little closer.
    val lift by animateFloatAsState(if (isHeld) 1.1f else 1f, bouncy(), label = "lift")

    /** Up into the drop, and only then is it sent. */
    fun fly() {
        if (isGone) return
        isGone = true
        feel.performHapticFeedback(HapticFeedbackType.Confirm)
        scope.launch {
            place.animateTo(Offset(place.value.x, -farEnough * 4.5f), tween(420, easing = FastOutLinearInEasing))
            send()
        }
    }

    BackHandler(enabled = !isGone, onBack = cancel)
    Stage(
        above = {
            Column(Modifier.padding(top = 12.dp), Arrangement.spacedBy(10.dp)) {
                Text(
                    stringResource(
                        when {
                            isGone -> R.string.hold_gone
                            isReady -> R.string.hold_let_go
                            else -> R.string.hold_title
                        }
                    ),
                    Modifier.popIn().semantics { heading() },
                    style = MaterialTheme.typography.headlineLarge
                )
                Text(
                    if (uris.size > 1) pluralStringResource(R.plurals.many_files, uris.size, uris.size) else name,
                    Modifier.popIn(1),
                    style = MaterialTheme.typography.bodyLarge,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1
                )
            }
        },
        below = {
            Column(Modifier.popIn(4), Arrangement.spacedBy(10.dp)) {
                BigButton(stringResource(R.string.hold_send), ::fly)
                QuietButton(stringResource(R.string.cancel)) { if (!isGone) cancel() }
            }
        },
        behind = {
            Mouth(
                out = { if (isGone) 1f else slidOut(-place.value.y, farEnough) },
                across = { 0.5f + place.value.x / width }
            )
        }
    ) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            ThisWay(Modifier.size(64.dp, 84.dp), isShown = { place.value == Offset.Zero && !isGone })
            Box(
                Modifier
                    .popIn(2)
                    .pointerInput(uris) {
                        coroutineScope {
                            val speed = VelocityTracker()
                            fun letGo(isDropped: Boolean) {
                                hand.letGo(isDropped)
                                isReady = false
                                isHeld = false
                                if (isDropped) {
                                    fly()
                                } else {
                                    launch { place.animateTo(Offset.Zero, bouncy()) }
                                }
                            }
                            detectDragGestures(
                                onDragStart = {
                                    if (isGone) return@detectDragGestures
                                    isHeld = true
                                    speed.resetTracking()
                                    feel.performHapticFeedback(HapticFeedbackType.GestureThresholdActivate)
                                    hand.take(name.ifEmpty { "file" }, uris.size, preview)
                                },
                                onDragEnd = {
                                    if (isGone) return@detectDragGestures
                                    val up = -speed.calculateVelocity().y
                                    letGo(isThrown(-place.value.y, up, farEnough, flick))
                                },
                                onDragCancel = { if (!isGone) letGo(false) }
                            ) { change, by ->
                                change.consume()
                                if (isGone) return@detectDragGestures
                                speed.addPointerInputChange(change)
                                val now = place.value + by
                                launch { place.snapTo(now) }
                                val out = slidOut(-now.y, farEnough)
                                hand.move(0.5f + now.x / width, out)
                                if ((out >= 1f) != isReady) {
                                    isReady = out >= 1f
                                    if (isReady) bursts++
                                    feel.performHapticFeedback(HapticFeedbackType.SegmentTick)
                                }
                            }
                        }
                    }
                    .absoluteOffset { IntOffset(place.value.x.roundToInt(), place.value.y.roundToInt()) }
                    .graphicsLayer {
                        val out = slidOut(-place.value.y, farEnough)
                        rotationZ = place.value.x / width * 34 - (lift - 1) * 30
                        // On its way into the drop, it gets narrow first, like something in a drain.
                        val past = (-place.value.y / farEnough - 1.4f) / 2
                        val gone = if (isGone) past.coerceIn(0f, 0.8f) else 0f
                        scaleX = lift * (1f - out * 0.18f) * (1 - gone)
                        scaleY = lift * (1f - out * 0.18f) * (1 - gone * 0.4f)
                    }
                    .size(236.dp),
                contentAlignment = Alignment.Center
            ) {
                // The ones below peek out, so several look like several.
                for (index in minOf(uris.size, 3) - 1 downTo 0) {
                    Box(
                        Modifier.size(212.dp).graphicsLayer { rotationZ = index * 9f }.clip(Waves)
                    ) { FilePicture(name, uris[index], Modifier.fillMaxSize()) }
                }
                WaveRing({ 1f }, Modifier.fillMaxSize())
                Bubbles(bursts, Modifier.fillMaxSize())
            }
        }
    }
}

/** A liquid drop at the upper edge, on the side of the Mac. It reaches down for what goes there, or brings it. */
@Composable
fun Mouth(out: () -> Float, across: () -> Float) {
    val berry = MaterialTheme.berry
    // Follows with a little swing, so it feels like a liquid and not like a thing.
    val reach by animateFloatAsState(out(), spring(dampingRatio = 0.4f, stiffness = 260f), label = "reach")
    val drop = remember { Path() }
    Canvas(Modifier.fillMaxSize()) {
        if (reach <= 0.01f) return@Canvas
        val middle = size.width * (0.5f + (across() - 0.5f) * 0.7f)
        val wide = size.width * (0.46f - 0.1f * reach)
        val deep = (18 + 150 * reach * reach).dp.toPx()
        drop.rewind()
        drop.moveTo(middle - wide, 0f)
        drop.cubicTo(middle - wide * 0.35f, 0f, middle - wide * 0.42f, deep, middle, deep)
        drop.cubicTo(middle + wide * 0.42f, deep, middle + wide * 0.35f, 0f, middle + wide, 0f)
        drop.close()
        drawPath(
            drop,
            Brush.linearGradient(
                listOf(berry.leftLight, berry.rightLight),
                Offset(middle - wide * 0.5f, 0f),
                Offset(middle + wide * 0.5f, deep)
            ),
            alpha = (reach * 1.6f).coerceIn(0f, 1f)
        )
    }
}

/** Three arrow heads that light up one after the other, upwards. */
@Composable
private fun ThisWay(modifier: Modifier, isShown: () -> Boolean) {
    val ink = MaterialTheme.colorScheme.onSurface
    val time = rememberInfiniteTransition(label = "way").animateFloat(
        initialValue = 0f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(tween(1500, easing = LinearEasing), RepeatMode.Restart),
        label = "time"
    )
    val isStill = isStill()
    Canvas(modifier) {
        if (!isShown()) return@Canvas
        val wing = size.width * 0.3f
        repeat(3) { index ->
            val low = size.height * (0.92f - index * 0.28f)
            val head = Path().apply {
                moveTo(center.x - wing, low)
                lineTo(center.x, low - wing * 0.8f)
                lineTo(center.x + wing, low)
            }
            val turn = ((time.value * 1.6f - index * 0.22f).coerceIn(0f, 1f)).let { if (it > 0.5f) 1 - it else it } * 2
            val line = Stroke(5.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round)
            drawPath(head, ink, alpha = if (isStill) 0.7f else 0.2f + 0.8f * turn, style = line)
        }
    }
}

/** Small enough to be on the Mac before the finger has moved much. Null for files without a picture. */
private fun smallJpeg(context: Context, uri: Uri): ByteArray? = try {
    val picture = context.contentResolver.loadThumbnail(uri, Size(360, 360), null)
    sequenceOf(75, 50, 25).map { quality ->
        ByteArrayOutputStream().also { picture.compress(Bitmap.CompressFormat.JPEG, quality, it) }.toByteArray()
    }.firstOrNull { it.size <= LiveMessage.LONGEST_PREVIEW }
} catch (_: Exception) {
    // Another app gives us the picture, and whatever goes wrong there comes out here.
    null
}
