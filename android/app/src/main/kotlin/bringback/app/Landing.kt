package bringback.app

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutLinearInEasing
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/** Which file lands next, of those that have arrived in full. Only ever the latest one. */
fun nextToLand(complete: List<String>, known: Set<String>): String? = complete.firstOrNull()?.takeIf { it !in known }

private fun List<Arrived>.complete() = filter { it.uri != null }.map { it.id }

/**
 * A file from the Mac falls out of a liquid drop at the upper edge, bounces, and leaves for its card
 * at the bottom. It lies over the screen, and every touch goes through it.
 *
 * Several files at once land as one. While [isAllowed] is false, nothing lands, and nothing is kept
 * for later.
 */
@Composable
fun Landing(arrived: List<Arrived>, isAllowed: Boolean) {
    if (isStill()) return
    val files by rememberUpdatedState(arrived)
    val mayLand by rememberUpdatedState(isAllowed)
    var known by remember { mutableStateOf(arrived.complete().toSet()) }
    var file by remember { mutableStateOf<Arrived?>(null) }
    // From 0, still inside the drop, to 1 in the middle of the screen. It bounces, so it goes beyond 1.
    val fall = remember { Animatable(0f) }
    // From 0 to 1, when it is in its card.
    val leave = remember { Animatable(0f) }
    var reach by remember { mutableFloatStateOf(0f) }
    var bursts by remember { mutableIntStateOf(0) }
    val context = LocalContext.current
    val feel = LocalHapticFeedback.current
    val height = LocalWindowInfo.current.containerSize.height.toFloat()
    val side = with(LocalDensity.current) { SIDE.toPx() }

    LaunchedEffect(Unit) {
        snapshotFlow { nextToLand(files.complete(), known) }.collect { id ->
            val next = files.firstOrNull { it.id == id } ?: return@collect
            known = files.complete().toSet()
            if (!mayLand) return@collect
            // It falls with its picture. Without one after a moment, it falls with its kind, such as PDF.
            val loading = launch { next.uri?.let { Pictures.load(context, it) } }
            withTimeoutOrNull(800) { loading.join() }
            fall.snapTo(0f)
            leave.snapTo(0f)
            file = next
            reach = 1f
            delay(280)
            launch {
                delay(170)
                reach = 0f
                bursts++
                feel.performHapticFeedback(HapticFeedbackType.Confirm)
            }
            fall.animateTo(1f, spring(dampingRatio = 0.52f, stiffness = 130f))
            delay(450)
            leave.animateTo(1f, tween(380, easing = FastOutLinearInEasing))
            file = null
        }
    }

    Box(Modifier.fillMaxSize().clearAndSetSemantics { }, Alignment.Center) {
        Mouth(out = { reach }, across = { 0.5f })
        file?.let {
            Box(
                Modifier.size(SIDE).graphicsLayer {
                    // Out of the drop, to the middle, and down to the card.
                    translationY = (fall.value - 1) * (height / 2 + side * 0.3f) + leave.value * height * 0.26f
                    // Narrow while it squeezes out, and round again when it is free.
                    val free = (fall.value * 1.6f).coerceIn(0f, 1f)
                    val far = 1 - leave.value * 0.75f
                    scaleX = (0.3f + 0.7f * free) * far
                    scaleY = (0.7f + 0.3f * free) * far
                    rotationZ = (1 - fall.value) * -16
                    alpha = 1 - leave.value * leave.value
                },
                contentAlignment = Alignment.Center
            ) {
                Box(Modifier.size(SIDE - 24.dp).clip(Waves)) { FilePicture(it.name, it.uri, Modifier.fillMaxSize()) }
                WaveRing({ 1f }, Modifier.fillMaxSize())
            }
        }
        Bubbles(bursts, Modifier.size(SIDE))
    }
}

private val SIDE = 236.dp
