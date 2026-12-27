package bringback.app

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.LinearOutSlowInEasing
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ripple
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Outline
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathMeasure
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin
import kotlin.time.Duration.Companion.milliseconds
import kotlinx.coroutines.delay

/** The sign of the app: a circle whose edge goes in and out. It starts at the top and runs clockwise. */
internal fun wave(size: Size, bumps: Int = 12, depth: Float = 0.055f): Path {
    val path = Path()
    val reach = size.minDimension / 2 / (1 + depth)
    val steps = bumps * 16
    for (step in 0 until steps) {
        val turn = 2 * PI * step / steps
        val far = reach * (1 + depth * cos(bumps * turn))
        val x = (size.width / 2 + far * sin(turn)).toFloat()
        val y = (size.height / 2 - far * cos(turn)).toFloat()
        if (step == 0) path.moveTo(x, y) else path.lineTo(x, y)
    }
    path.close()
    return path
}

class WaveShape(private val bumps: Int = 12, private val depth: Float = 0.055f) : Shape {
    override fun createOutline(size: Size, layoutDirection: LayoutDirection, density: Density) =
        Outline.Generic(wave(size, bumps, depth))
}

val Waves: Shape = WaveShape()
val SmallWaves: Shape = WaveShape(bumps = 9, depth = 0.07f)

/** Gets a little smaller while a finger is on it. */
@Composable
fun Modifier.givesWay(touches: MutableInteractionSource): Modifier {
    val isPressed by touches.collectIsPressedAsState()
    val scale = animateFloatAsState(if (isPressed) 0.92f else 1f, bouncy(), label = "press")
    return graphicsLayer {
        scaleX = scale.value
        scaleY = scale.value
    }
}

private fun Modifier.halo(color: Color) = drawBehind {
    val reach = size.minDimension * 0.68f
    drawCircle(
        Brush.radialGradient(
            0.6f to color,
            0.82f to color.copy(alpha = color.alpha * 0.32f),
            // Not Color.Transparent, which is black and would darken the edge.
            1f to color.copy(alpha = 0f),
            radius = reach
        ),
        reach
    )
}

/**
 * The big button. Its edge turns slowly for a while, and [sign] stays upright. [description] says what
 * it does, because it only shows a sign.
 */
@Composable
fun WaveButton(description: String, side: Dp, onClick: () -> Unit, sign: @Composable () -> Unit) {
    val touches = remember { MutableInteractionSource() }
    val berry = MaterialTheme.berry
    val turn = remember { Animatable(0f) }
    LaunchedEffect(Unit) { turn.animateTo(180f, tween(50_000, easing = LinearOutSlowInEasing)) }
    Box(Modifier.givesWay(touches).halo(berry.halo).size(side), Alignment.Center) {
        Box(Modifier.fillMaxSize().graphicsLayer { rotationZ = turn.value }.background(berry.wave, Waves))
        Box(
            Modifier
                .fillMaxSize()
                .clip(CircleShape)
                .clickable(touches, ripple(), role = Role.Button, onClick = onClick)
                .semantics { contentDescription = description },
            contentAlignment = Alignment.Center
        ) { Hopping(touches, sign) }
    }
}

/** Jumps up under a finger, and hops a few times by itself to say: this way. */
@Composable
private fun Hopping(touches: MutableInteractionSource, content: @Composable () -> Unit) {
    val isPressed by touches.collectIsPressedAsState()
    val hop = remember { Animatable(0f) }
    val isStill = isStill()
    LaunchedEffect(isPressed) {
        hop.animateTo(if (isPressed) 1f else 0f, bouncy())
        if (isPressed || isStill) return@LaunchedEffect
        repeat(5) {
            delay(4000.milliseconds)
            hop.animateTo(0.7f, tween(160))
            hop.animateTo(0f, bouncy())
        }
    }
    Box(Modifier.graphicsLayer { translationY = -hop.value * 20.dp.toPx() }) { content() }
}

@Composable
fun ArrowUp(side: Dp) {
    val ink = MaterialTheme.berry.onColor
    Canvas(Modifier.size(side)) {
        val thick = size.width * 0.19f
        val top = Offset(center.x, thick / 2)
        val wing = size.width * 0.38f
        drawLine(ink, Offset(center.x, size.height - thick / 2), top, thick, StrokeCap.Round)
        val head = Path().apply {
            moveTo(center.x - wing, top.y + wing)
            lineTo(top.x, top.y)
            lineTo(center.x + wing, top.y + wing)
        }
        drawPath(head, ink, style = Stroke(thick, cap = StrokeCap.Round, join = StrokeJoin.Round))
    }
}

/** What is being sent, with a line around it that shows how far it is, and a mark at the end. */
@Composable
fun WavePicture(files: List<Sending>, side: Dp, modifier: Modifier = Modifier) {
    if (files.isEmpty()) return
    val now = files.firstOrNull { !it.isOver } ?: files.cover()
    val isOver = files.all { it.isOver }
    val progress = animateFloatAsState(files.progress(), label = "progress")
    Box(modifier.size(side)) {
        Box(Modifier.fillMaxSize().padding(side * 0.095f).clip(Waves)) {
            FilePicture(now.name, now.uri, Modifier.fillMaxSize())
        }
        if (!isOver && files.progress() == 0f) {
            // Nothing to measure yet.
            Searching(Modifier.fillMaxSize())
        } else {
            WaveRing({ progress.value }, Modifier.fillMaxSize())
        }
        if (isOver) {
            val mark = Modifier.align(Alignment.BottomEnd).offset(side * 0.02f, 0.dp).size(side * 0.32f)
            if (files.all { it.state is Sending.State.Done }) {
                val drawn = remember { Animatable(0f) }
                LaunchedEffect(Unit) { drawn.animateTo(1f, tween(420, delayMillis = 200)) }
                Check(mark) { drawn.value }
            } else {
                Trouble(mark)
            }
        }
    }
}

/** A part of the line that goes round while we wait for the Mac. */
@Composable
fun Searching(modifier: Modifier = Modifier) {
    val turn = rememberInfiniteTransition(label = "searching").animateFloat(
        initialValue = 0f,
        targetValue = 360f,
        animationSpec = infiniteRepeatable(tween(2400, easing = LinearEasing)),
        label = "turn"
    )
    WaveRing({ 0.28f }, modifier.graphicsLayer { rotationZ = turn.value })
}

/** [progress] goes from 0 to 1. It is read only while drawing. */
@Composable
fun WaveRing(progress: () -> Float, modifier: Modifier = Modifier) {
    val berry = MaterialTheme.berry
    Spacer(
        modifier.drawWithCache {
            val thick = size.minDimension * 0.036f
            val line = Stroke(thick, cap = StrokeCap.Round, join = StrokeJoin.Round)
            val whole = wave(Size(size.width - thick, size.height - thick))
            whole.translate(Offset(thick / 2, thick / 2))
            val measure = PathMeasure().apply { setPath(whole, forceClosed = true) }
            val part = Path()
            onDrawBehind {
                drawPath(whole, berry.track, style = line)
                val share = progress().coerceIn(0f, 1f)
                if (share >= 1f) {
                    drawPath(whole, berry.ring, style = line)
                } else if (share > 0f) {
                    part.rewind()
                    measure.getSegment(0f, measure.length * share, part)
                    drawPath(part, berry.ring, style = line)
                }
            }
        }
    )
}
