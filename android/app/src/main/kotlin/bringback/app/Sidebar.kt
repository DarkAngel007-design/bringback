package bringback.app

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp

/**
 * How wide the buttons next to the Mac's picture are, in dp. The less they take, the larger the picture is.
 *
 * It is either [SLIM], a strip of icons, or wide enough for everything. [keep] saves it for the next time.
 */
class Sidebar(last: Float, private val keep: (Float) -> Unit) {
    private var width by mutableFloatStateOf(settled(last))

    /** Where it goes back to from the strip. */
    private var wide = if (last >= LEAST) last else USUAL

    /** A finger holds it right now. */
    var isMoving by mutableStateOf(false)
        private set

    /** What fits into [room]. A strip makes way for as long as something [isOpen] in it. */
    fun shown(room: Float, isOpen: Boolean): Float =
        (if (isOpen && !isMoving && width < LEAST) wide else width).coerceIn(SLIM, most(room))

    fun hold(room: Float, isOpen: Boolean) {
        width = shown(room, isOpen)
        isMoving = true
    }

    fun drag(by: Float, room: Float) {
        width = (width + by).coerceIn(SLIM, most(room))
    }

    fun release() {
        isMoving = false
        become(settled(width))
    }

    fun shrink() = become(SLIM)

    fun widen() = become(wide)

    private fun become(new: Float) {
        width = new
        if (new >= LEAST) wide = new
        keep(new)
    }

    companion object {
        const val SLIM = 76f
        const val LEAST = 216f
        const val USUAL = 268f

        /** Nothing in between, because neither the icons nor the words would fit. */
        private fun settled(width: Float) = when {
            width < (SLIM + LEAST) / 2 -> SLIM
            width < LEAST -> LEAST
            else -> width
        }

        /** The picture keeps at least half. */
        private fun most(room: Float) = maxOf(room / 2, LEAST)
    }
}

/** Between the picture and the buttons. Dragging changes the width, and a tap changes between the strip and all. */
@Composable
fun Grip(sidebar: Sidebar, room: Float, isOpen: Boolean, closeDrawer: () -> Unit) {
    val density = LocalDensity.current.density
    val isSlim = sidebar.shown(room, isOpen) < Sidebar.LEAST
    val name = stringResource(R.string.sidebar)
    val state = stringResource(if (isSlim) R.string.sidebar_slim else R.string.sidebar_wide)
    val action = stringResource(if (isSlim) R.string.sidebar_widen else R.string.sidebar_shrink)
    val drag = rememberDraggableState { sidebar.drag(-it / density, room) }
    Box(
        Modifier.width(24.dp).fillMaxHeight()
            .draggable(
                drag,
                Orientation.Horizontal,
                onDragStarted = { sidebar.hold(room, isOpen) },
                onDragStopped = {
                    sidebar.release()
                    // Or it would have to stay wide for what is open.
                    if (sidebar.shown(room, false) < Sidebar.LEAST) closeDrawer()
                },
                reverseDirection = LocalLayoutDirection.current == LayoutDirection.Rtl
            )
            .clickable(remember { MutableInteractionSource() }, null, onClickLabel = action, role = Role.Button) {
                if (isSlim) {
                    sidebar.widen()
                } else {
                    sidebar.shrink()
                    closeDrawer()
                }
            }
            .semantics {
                contentDescription = name
                stateDescription = state
            },
        Alignment.Center
    ) {
        val color = if (sidebar.isMoving) MaterialTheme.berry.wave else Color.White.copy(alpha = 0.55f)
        Box(Modifier.size(5.dp, 56.dp).clip(CircleShape).background(color))
    }
}
