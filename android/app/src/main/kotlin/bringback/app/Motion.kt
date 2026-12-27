package bringback.app

import android.animation.ValueAnimator
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.SpringSpec
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.Canvas
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.unit.dp
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin
import kotlin.random.Random
import kotlinx.coroutines.delay

/** The person has turned animations off in Android's settings. Nothing may move by itself then. */
@Composable
fun isStill(): Boolean = remember { !ValueAnimator.areAnimatorsEnabled() }

/** Shoots a little over its goal and comes back. */
fun <T> bouncy(): SpringSpec<T> = spring(dampingRatio = 0.52f, stiffness = Spring.StiffnessMediumLow)

/** Pops up when it comes on the screen. With a different [turn], several follow each other. */
@Composable
fun Modifier.popIn(turn: Int = 0): Modifier {
    val isStill = isStill()
    val shown = remember { Animatable(if (isStill) 1f else 0f) }
    LaunchedEffect(Unit) {
        delay(turn * 55L)
        shown.animateTo(1f, bouncy())
    }
    return graphicsLayer {
        val size = 0.72f + 0.28f * shown.value
        scaleX = size
        scaleY = size
        translationY = (1 - shown.value) * 28.dp.toPx()
        alpha = (shown.value * 1.6f).coerceIn(0f, 1f)
    }
}

/** One screen grows into the place of the other. */
@Composable
fun <T> Swap(now: T, label: String, content: @Composable (T) -> Unit) {
    AnimatedContent(
        now,
        transitionSpec = {
            (fadeIn(tween(220)) + scaleIn(tween(260), initialScale = 0.94f)) togetherWith fadeOut(tween(140))
        },
        label = label
    ) { content(it) }
}

/** Bubbles that fly apart from the middle, each time [round] goes up. */
@Composable
fun Bubbles(round: Int, modifier: Modifier = Modifier) {
    if (isStill() || round == 0) return
    val berry = MaterialTheme.berry
    val colors = listOf(berry.wave, berry.files, Color.White)
    val time = remember(round) { Animatable(0f) }
    val all = remember(round) {
        val random = Random(round)
        // Each one a good step further round, so they never fly in clumps.
        List(18) { index -> Triple(index * 2.4f, 70 + random.nextInt(130), 6 + random.nextInt(18)) }
    }
    LaunchedEffect(round) { time.animateTo(1f, tween(900, easing = LinearEasing)) }
    Canvas(modifier) {
        val now = time.value
        if (now <= 0f || now >= 1f) return@Canvas
        val far = 1 - (1 - now) * (1 - now) * (1 - now)
        all.forEachIndexed { index, (way, reach, side) ->
            drawCircle(
                colors[index % colors.size],
                side.dp.toPx() / 2 * (now * 5).coerceAtMost(1f),
                center + Offset(cos(way), sin(way)) * (reach.dp.toPx() * far),
                alpha = ((1 - now) * 2).coerceAtMost(1f)
            )
        }
    }
}

private class Scrap(random: Random) {
    val way = random.nextFloat() * 2 * PI.toFloat()
    val speed = 0.55f + random.nextFloat() * 0.75f
    val spin = (random.nextFloat() - 0.5f) * 900
    val color = random.nextInt(4)
    val side = 7 + random.nextInt(8)
    val isRound = random.nextInt(3) == 0
}

/** Once, from the middle outwards. It draws over its own edges. */
@Composable
fun Confetti(modifier: Modifier = Modifier) {
    if (isStill()) return
    val berry = MaterialTheme.berry
    val colors = listOf(berry.photos, berry.files, berry.copied, berry.wave)
    val scraps = remember { Random(7).let { random -> List(34) { Scrap(random) } } }
    val time = remember { Animatable(0f) }
    LaunchedEffect(Unit) { time.animateTo(1f, tween(1500, delayMillis = 120, easing = LinearEasing)) }
    Canvas(modifier) {
        val now = time.value
        if (now <= 0f || now >= 1f) return@Canvas
        // Fast at first, then slower, while everything falls.
        val out = (1 - (1 - now) * (1 - now)) * 230.dp.toPx()
        val fall = now * now * 210.dp.toPx()
        scraps.forEach { scrap ->
            val far = out * scrap.speed
            val at = center + Offset(cos(scrap.way) * far, sin(scrap.way) * far - 40.dp.toPx() * now + fall)
            val side = scrap.side.dp.toPx()
            val fade = ((1 - now) * 3).coerceAtMost(1f)
            if (scrap.isRound) {
                drawCircle(colors[scrap.color], side / 2, at, alpha = fade)
            } else {
                rotate(scrap.spin * now, at) {
                    drawRoundRect(
                        colors[scrap.color],
                        at - Offset(side / 2, side * 0.3f),
                        Size(side, side * 0.6f),
                        CornerRadius(side * 0.2f),
                        alpha = fade
                    )
                }
            }
        }
    }
}
