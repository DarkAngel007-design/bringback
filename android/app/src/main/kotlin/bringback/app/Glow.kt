package bringback.app

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle

/** How bright a light is from its middle (0) to its edge (1). Soft like a blurred circle, but cheap to draw. */
private val falloff = listOf(
    0f to 1f,
    0.4f to 0.97f,
    0.54f to 0.8f,
    0.67f to 0.5f,
    0.8f to 0.2f,
    0.9f to 0.06f,
    1f to 0f
)

private fun light(color: Color, strength: Float, reach: Float): Brush {
    val stops = falloff.map { (place, share) -> place to color.copy(alpha = share * strength) }.toTypedArray()
    return Brush.radialGradient(*stops, center = Offset.Zero, radius = reach)
}

/**
 * Violet and pink light. It drifts for a while after the screen opens and then rests, because a
 * picture that never stops moving uses up the battery. [across] and [down] say where it is.
 */
@Composable
fun Glow(modifier: Modifier = Modifier, across: Float = 0.5f, down: Float = 0.5f) {
    val berry = MaterialTheme.berry
    val drift = remember { Animatable(0f) }
    val owner = LocalLifecycleOwner.current
    LaunchedEffect(owner) {
        owner.lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            repeat(3) {
                drift.animateTo(1f, tween(9000, easing = FastOutSlowInEasing))
                drift.animateTo(0f, tween(9000, easing = FastOutSlowInEasing))
            }
        }
    }
    Spacer(
        modifier.fillMaxSize().drawWithCache {
            val unit = minOf(size.width, size.height)
            val middle = Offset(size.width * across, size.height * down)
            val (leftReach, rightReach) = unit * 0.62f to unit * 0.56f
            val left = light(berry.leftLight, berry.lightStrength, leftReach)
            val right = light(berry.rightLight, berry.lightStrength, rightReach)
            onDrawBehind {
                // Read only while drawing, so nothing else is worked out again for each picture.
                val move = (drift.value - 0.5f) * unit * 0.09f
                translate(middle.x - unit * 0.18f + move, middle.y + move) {
                    drawCircle(left, leftReach, Offset.Zero)
                }
                translate(middle.x + unit * 0.27f - move, middle.y + unit * 0.21f - move) {
                    drawCircle(right, rightReach, Offset.Zero)
                }
            }
        }
    )
}

/** Looks on from outside. Buttons and scrolling work as always. */
private fun Modifier.watchFinger(finger: MutableState<Offset?>) = pointerInput(Unit) {
    awaitPointerEventScope {
        while (true) {
            val touches = awaitPointerEvent(PointerEventPass.Initial).changes
            finger.value = touches.firstOrNull { it.pressed }?.position
        }
    }
}

/**
 * The frame of every screen: something above, the big shape in the light, something below. On a
 * phone that lies on its side, the shape moves next to the rest.
 */
@Composable
fun Stage(
    above: @Composable () -> Unit,
    below: @Composable () -> Unit,
    hasFloaters: Boolean = false,
    /** Lies on the light, and under everything else. */
    behind: @Composable () -> Unit = {},
    shape: @Composable BoxScope.() -> Unit
) {
    // Only read while the small things move, so a touch does not work out the screen again.
    val finger = remember { mutableStateOf<Offset?>(null) }
    val ground = Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background)
    BoxWithConstraints(if (hasFloaters) ground.watchFinger(finger) else ground) {
        val isWide = maxWidth > maxHeight && maxWidth >= 560.dp
        val tallest = maxHeight
        if (isWide) {
            Glow(across = 0.76f)
            if (hasFloaters) Floaters(finger, true, maxWidth.value, maxHeight.value)
            behind()
            Row(Modifier.fillMaxSize().safeDrawingPadding().padding(horizontal = 24.dp, vertical = 12.dp)) {
                Column(
                    Modifier.weight(1f).fillMaxHeight().verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(20.dp, Alignment.CenterVertically)
                ) {
                    above()
                    below()
                }
                Box(Modifier.weight(1f).fillMaxHeight(), contentAlignment = Alignment.Center, content = shape)
            }
        } else {
            Glow()
            if (hasFloaters) Floaters(finger, false, maxWidth.value, maxHeight.value)
            behind()
            Column(
                Modifier
                    .fillMaxSize()
                    .verticalScroll(rememberScrollState())
                    .heightIn(min = tallest)
                    .safeDrawingPadding()
                    .padding(horizontal = 20.dp, vertical = 12.dp),
                verticalArrangement = Arrangement.SpaceBetween,
                horizontalAlignment = Alignment.CenterHorizontally
            ) {
                Box(Modifier.widthIn(max = 520.dp).fillMaxWidth()) { above() }
                Box(Modifier.fillMaxWidth().padding(vertical = 20.dp), Alignment.Center, content = shape)
                Box(Modifier.widthIn(max = 520.dp).fillMaxWidth()) { below() }
            }
        }
    }
}
