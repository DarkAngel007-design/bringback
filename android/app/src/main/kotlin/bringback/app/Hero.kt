package bringback.app

import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.unit.dp

enum class HeroState { APART, TOGETHER, MOVING }

/** A phone and a Mac, and what is between them: nothing yet, a line, or something on its way. */
@Composable
fun Hero(state: HeroState, modifier: Modifier = Modifier) {
    val colors = MaterialTheme.colorScheme
    // Only while something is really on its way. An animation that always runs would use up the battery.
    val place = if (state == HeroState.MOVING) travel() else 0f
    Canvas(modifier) {
        val line = Stroke(3.dp.toPx(), cap = StrokeCap.Round)
        val middle = size.height / 2
        val phone = Size(46.dp.toPx(), 86.dp.toPx())
        val mac = Size(112.dp.toPx(), 72.dp.toPx())
        val gap = 88.dp.toPx()
        val left = (size.width - phone.width - gap - mac.width) / 2
        val macLeft = left + phone.width + gap
        drawPhone(Offset(left, middle - phone.height / 2), phone, colors.onSurface, colors.surfaceContainerLow, line)
        drawMac(
            Offset(macLeft, middle - mac.height / 2 - 3.dp.toPx()),
            mac,
            colors.onSurface,
            colors.surfaceContainerLow,
            line
        )

        val from = left + phone.width + 14.dp.toPx()
        val to = macLeft - 14.dp.toPx()
        val count = 7
        for (index in 0 until count) {
            val share = index / (count - 1f)
            val isLit = when (state) {
                HeroState.APART -> false
                HeroState.TOGETHER -> true
                HeroState.MOVING -> false
            }
            drawCircle(
                if (isLit) colors.secondary.copy(alpha = 0.75f) else colors.outlineVariant,
                2.6.dp.toPx(),
                Offset(from + (to - from) * share, middle)
            )
        }
        if (state == HeroState.MOVING) {
            val side = 18.dp.toPx()
            val center = Offset(from + (to - from) * place, middle)
            drawRoundRect(
                Color(0xFFFFB238),
                Offset(center.x - side / 2, center.y - side * 0.62f),
                Size(side, side * 1.24f),
                CornerRadius(4.dp.toPx()),
                // Fades in at the phone and out at the Mac.
                alpha = (minOf(place, 1 - place) * 6).coerceAtMost(1f)
            )
        }
    }
}

/** From 0 at the phone to 1 at the Mac, again and again. */
@Composable
private fun travel(): Float {
    val way by rememberInfiniteTransition(label = "hero").animateFloat(
        initialValue = 0f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(tween(1400, easing = LinearEasing), RepeatMode.Restart),
        label = "way"
    )
    return way
}

private fun DrawScope.drawPhone(at: Offset, size: Size, ink: Color, fill: Color, line: Stroke) {
    val corner = CornerRadius(10.dp.toPx())
    drawRoundRect(fill, at, size, corner)
    drawRoundRect(ink, at, size, corner, style = line)
    val bar = 14.dp.toPx()
    val center = at.x + size.width / 2
    val low = at.y + size.height - 8.dp.toPx()
    drawLine(ink, Offset(center - bar / 2, low), Offset(center + bar / 2, low), 2.5.dp.toPx(), StrokeCap.Round)
}

private fun DrawScope.drawMac(at: Offset, size: Size, ink: Color, fill: Color, line: Stroke) {
    val side = 10.dp.toPx()
    val corner = CornerRadius(8.dp.toPx())
    val screen = Size(size.width - side * 2, size.height)
    drawRoundRect(fill, Offset(at.x + side, at.y), screen, corner)
    drawRoundRect(ink, Offset(at.x + side, at.y), screen, corner, style = line)
    // The notch, where files arrive.
    val notch = Size(24.dp.toPx(), 6.dp.toPx())
    drawRoundRect(ink, Offset(at.x + size.width / 2 - notch.width / 2, at.y), notch, CornerRadius(3.dp.toPx()))
    val foot = at.y + size.height + 6.dp.toPx()
    drawLine(ink, Offset(at.x, foot), Offset(at.x + size.width, foot), line.width * 1.4f, StrokeCap.Round)
}
