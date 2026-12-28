package bringback.app

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.drag
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.ClipOp
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import bringback.link.Desk
import kotlin.math.max
import kotlin.math.min

/** A finger draws a frame on the Mac's picture, and [take] gets what is in it once the finger lets go. */
@Composable
fun SnipFrame(look: Look, room: Size, take: (Desk.Area) -> Unit) {
    var frame by remember { mutableStateOf<Rect?>(null) }
    val feel = LocalHapticFeedback.current
    val done by rememberUpdatedState(take)
    val color = MaterialTheme.berry.wave
    Box(
        Modifier.fillMaxSize().pointerInput(room) {
            awaitEachGesture {
                val start = awaitFirstDown().also { it.consume() }
                var end = start.position
                val isWhole = drag(start.id) {
                    it.consume()
                    end = it.position
                    frame = Rect(
                        min(start.position.x, end.x),
                        min(start.position.y, end.y),
                        max(start.position.x, end.x),
                        max(start.position.y, end.y)
                    )
                }
                val drawn = frame
                frame = null
                // A tap is no frame, and neither is a drag that Android has taken away.
                if (drawn == null || !isWhole || min(drawn.width, drawn.height) < LEAST.toPx()) return@awaitEachGesture
                look.area(drawn, room)?.let {
                    feel.performHapticFeedback(HapticFeedbackType.Confirm)
                    done(it)
                }
            }
        },
        Alignment.TopCenter
    ) {
        Canvas(Modifier.fillMaxSize()) {
            val now = frame
            if (now == null) {
                drawRect(SHADE)
            } else {
                clipRect(now.left, now.top, now.right, now.bottom, ClipOp.Difference) { drawRect(SHADE) }
                drawRect(color, Offset(now.left, now.top), now.size, style = Stroke(2.5.dp.toPx()))
            }
        }
        if (frame == null) {
            Text(
                stringResource(R.string.snip_hint),
                Modifier.padding(16.dp).background(Color.Black.copy(alpha = 0.75f), CircleShape)
                    .padding(horizontal = 18.dp, vertical = 10.dp),
                color = Color.White,
                style = MaterialTheme.typography.labelLarge
            )
        }
    }
}

private val LEAST = 20.dp
private val SHADE = Color.Black.copy(alpha = 0.45f)
