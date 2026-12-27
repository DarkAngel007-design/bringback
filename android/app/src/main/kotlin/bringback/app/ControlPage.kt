package bringback.app

import android.graphics.SurfaceTexture
import android.util.Log
import android.view.Surface
import android.view.TextureView
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.displayCutoutPadding
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.LocalViewConfiguration
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import bringback.app.ControlActivity.State
import bringback.link.ControlInput
import bringback.link.ControlInput.Key
import bringback.link.ControlInput.What
import bringback.link.DisplayLine
import bringback.link.MacAddress
import java.io.IOException
import kotlin.math.max
import kotlin.math.min
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** The Mac on this phone. [line] gets its picture, and [say] tells it what the fingers do. */
@Composable
fun ControlPage(
    state: State,
    say: (ControlInput) -> Unit,
    line: () -> DisplayLine?,
    unlock: () -> Unit,
    close: () -> Unit
) {
    Box(Modifier.fillMaxSize().background(Color.Black)) {
        when (state) {
            is State.Open -> Desk(state, say, line, close)
            is State.Opening -> Waiting(if (state.isAsking) R.string.control_asking else null, null, close)
            is State.Locked -> Waiting(state.text, unlock, close)
        }
    }
}

@Composable
private fun Waiting(text: Int?, unlock: (() -> Unit)?, close: () -> Unit) {
    Column(
        Modifier.fillMaxSize().padding(32.dp),
        Arrangement.spacedBy(20.dp, Alignment.CenterVertically),
        Alignment.CenterHorizontally
    ) {
        if (unlock == null) CircularProgressIndicator(Modifier.size(56.dp), MaterialTheme.berry.wave, 5.dp)
        if (text != null) {
            Text(
                stringResource(text),
                Modifier.semantics { liveRegion = LiveRegionMode.Polite },
                color = Color.White,
                textAlign = TextAlign.Center,
                style = MaterialTheme.typography.bodyLarge
            )
        }
        if (unlock != null) BigButton(stringResource(R.string.control_open), unlock)
        QuietButton(stringResource(R.string.back), close)
    }
}

/** Where the pointer is, and how close the person looks. All in shares of the Mac's display. */
private class Look {
    var pointer by mutableStateOf(Offset(0.5f, 0.5f))
    var zoom by mutableFloatStateOf(1f)

    /** Width over height, once the Mac has sent its first picture. */
    var shape by mutableFloatStateOf(1.6f)

    /** The whole display inside of [room], before any zoom. */
    fun fit(room: Size): Size {
        val width = min(room.width, room.height * shape)
        return Size(width, width / shape)
    }

    /** Keeps the pointer in the middle, but shows nothing from beyond the edge. */
    fun shift(room: Size): Offset {
        val fit = fit(room)
        fun one(at: Float, length: Float, space: Float): Float {
            val free = max(0f, (length * zoom - space) / 2)
            return ((0.5f - at) * length * zoom).coerceIn(-free, free)
        }
        return Offset(one(pointer.x, fit.width, room.width), one(pointer.y, fit.height, room.height))
    }
}

@Composable
private fun Desk(open: State.Open, say: (ControlInput) -> Unit, line: () -> DisplayLine?, close: () -> Unit) {
    val look = remember { Look() }
    var showsScreen by remember { mutableStateOf(true) }
    var isTyping by remember { mutableStateOf(false) }
    // Pointer and keyboard may work all the same.
    var isAllowed by remember { mutableStateOf(true) }
    Column(Modifier.fillMaxSize().displayCutoutPadding().imePadding()) {
        BoxWithConstraints(Modifier.weight(1f).fillMaxWidth(), Alignment.Center) {
            val room = with(LocalDensity.current) { Size(maxWidth.toPx(), maxHeight.toPx()) }
            if (showsScreen && isAllowed) {
                Picture(open, look, room, line) { end ->
                    if (end == DisplayLine.End.NOT_ALLOWED) isAllowed = false else close()
                }
            } else {
                Text(
                    stringResource(
                        if (showsScreen) R.string.control_not_allowed else R.string.control_pad,
                        stringResource(R.string.app_name)
                    ),
                    Modifier.padding(40.dp),
                    color = Color.White.copy(alpha = 0.6f),
                    textAlign = TextAlign.Center,
                    style = MaterialTheme.typography.bodyLarge
                )
            }
            Fingers(look, room, showsScreen && isAllowed, say)
        }
        if (isTyping) Keyboard(say)
        Row(
            Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp),
            Arrangement.spacedBy(12.dp, Alignment.CenterHorizontally)
        ) {
            Round(R.drawable.ic_close, R.string.control_close, false, close)
            Round(R.drawable.ic_laptop, R.string.control_screen, showsScreen) {
                showsScreen = true
                isAllowed = true
            }
            Round(R.drawable.ic_pointer, R.string.control_trackpad, !showsScreen) { showsScreen = false }
            Round(R.drawable.ic_keyboard, R.string.control_keyboard, isTyping) { isTyping = !isTyping }
        }
    }
}

@Composable
private fun Round(icon: Int, name: Int, isOn: Boolean, onClick: () -> Unit) {
    val text = stringResource(name)
    val berry = MaterialTheme.berry
    val fill = if (isOn) berry.wave else Color.White.copy(alpha = 0.12f)
    Panel(Modifier.semantics { contentDescription = text }, CircleShape, onClick) {
        Box(Modifier.size(52.dp).background(fill), Alignment.Center) {
            Icon(painterResource(icon), null, Modifier.size(24.dp), if (isOn) berry.onColor else Color.White)
        }
    }
}

@Composable
private fun Picture(
    open: State.Open,
    look: Look,
    room: Size,
    line: () -> DisplayLine?,
    ended: (DisplayLine.End) -> Unit
) {
    val scope = rememberCoroutineScope()
    val source = remember(open) { Source(open, line, scope, { look.shape = it }, ended) }
    DisposableEffect(source) { onDispose(source::stop) }
    val fit = look.fit(room)
    val name = stringResource(R.string.control_screen)
    with(LocalDensity.current) {
        AndroidView(
            { context -> TextureView(context).apply { surfaceTextureListener = source } },
            Modifier.size(fit.width.toDp(), fit.height.toDp())
                .graphicsLayer {
                    scaleX = look.zoom
                    scaleY = look.zoom
                    look.shift(room).let {
                        translationX = it.x
                        translationY = it.y
                    }
                }
                .semantics { contentDescription = name }
        )
    }
}

/** Gets the picture for as long as there is something to draw it on. */
private class Source(
    private val open: State.Open,
    private val line: () -> DisplayLine?,
    private val scope: CoroutineScope,
    private val shaped: (Float) -> Unit,
    private val ended: (DisplayLine.End) -> Unit
) : TextureView.SurfaceTextureListener {
    private var holding: DisplayLine? = null
    private var isStopped = false

    override fun onSurfaceTextureAvailable(texture: SurfaceTexture, width: Int, height: Int) {
        scope.launch(Dispatchers.IO) {
            val end = show(texture)
            // Also when the Mac has locked it.
            if (!isStopped) launch(Dispatchers.Main) { ended(end) }
        }
    }

    private fun show(texture: SurfaceTexture): DisplayLine.End {
        val holding = line() ?: return DisplayLine.End.LOST
        this.holding = holding
        val address = MacAddress(open.address, open.port)
        val screen = DisplayLine.Screen(LONGEST, LONGEST, address.isFar)
        val surface = Surface(texture)
        return try {
            MacPicture(surface, LONGEST, LONGEST, { width, height ->
                texture.setDefaultBufferSize(width, height)
                shaped(width.toFloat() / height)
            }).use { holding.hold(address, screen, open.token, it::take) }
        } catch (error: IllegalStateException) {
            Log.w("Control", "Could not draw the Mac", error)
            DisplayLine.End.LOST
        } catch (error: IOException) {
            Log.w("Control", "Could not draw the Mac", error)
            DisplayLine.End.LOST
        } finally {
            surface.release()
        }
    }

    fun stop() {
        isStopped = true
        holding?.hangUp()
    }

    override fun onSurfaceTextureSizeChanged(texture: SurfaceTexture, width: Int, height: Int) = Unit

    override fun onSurfaceTextureDestroyed(texture: SurfaceTexture): Boolean {
        stop()
        return true
    }

    override fun onSurfaceTextureUpdated(texture: SurfaceTexture) = Unit

    private companion object {
        /** Sharp enough to zoom in on a phone. */
        const val LONGEST = 2400
    }
}

@Composable
private fun Fingers(look: Look, room: Size, hasScreen: Boolean, say: (ControlInput) -> Unit) {
    val density = LocalDensity.current.density
    val slop = LocalViewConfiguration.current.touchSlop
    val feel = LocalHapticFeedback.current
    val scope = rememberCoroutineScope()
    // Scrolls on after the fingers have left, until the next one stops it.
    var rolling by remember { mutableStateOf<Job?>(null) }
    val pad = remember(room, hasScreen) {
        object : Touchpad.Pad {
            private var pinched = 1f

            override fun move(by: Offset) {
                val step = quicker(by, density)
                if (!hasScreen) return say(ControlInput.Move(step.x / density, step.y / density))
                val fit = look.fit(room)
                look.pointer = Offset(
                    (look.pointer.x + step.x / (fit.width * look.zoom)).coerceIn(0f, 1f),
                    (look.pointer.y + step.y / (fit.height * look.zoom)).coerceIn(0f, 1f)
                )
                say(ControlInput.Place(look.pointer.x, look.pointer.y))
            }

            override fun scroll(by: Offset) = say(ControlInput.Scroll(by.x * SCROLL / density, by.y * SCROLL / density))

            override fun fling(speed: Offset) {
                rolling = scope.launch {
                    var now = speed.coerce(FASTEST * density)
                    while (now.getDistance() > SLOWEST * density) {
                        delay(FRAME)
                        scroll(now * (FRAME / 1000f))
                        now *= FADES
                    }
                }
            }

            override fun zoom(factor: Float) {
                if (hasScreen) {
                    look.zoom = (look.zoom * factor).coerceIn(1f, 6f)
                    return
                }
                // Nothing to look at closely here, so what is on the Mac gets larger, step by step.
                pinched *= factor
                if (pinched !in 1 / STEP..STEP) {
                    say(ControlInput.Gesture(if (pinched > 1) What.ZOOM_IN else What.ZOOM_OUT))
                    pinched = 1f
                }
            }

            override fun swipe(way: Touchpad.Way) = gesture(
                when (way) {
                    Touchpad.Way.UP -> What.MISSION_CONTROL
                    Touchpad.Way.DOWN -> What.APP_WINDOWS
                    // The desktops move along with the fingers, as on the Mac.
                    Touchpad.Way.LEFT -> What.NEXT_SPACE
                    Touchpad.Way.RIGHT -> What.PREVIOUS_SPACE
                }
            )

            override fun pinch(isClosing: Boolean) = gesture(if (isClosing) What.APPS else What.SHOW_DESKTOP)

            private fun gesture(what: What) = tap(ControlInput.Gesture(what))

            override fun click() = tap(ControlInput.Click)

            override fun rightClick() = tap(ControlInput.RightClick)

            override fun press() = tap(ControlInput.Press)

            override fun release() = say(ControlInput.Release)

            private fun tap(input: ControlInput) {
                feel.performHapticFeedback(HapticFeedbackType.VirtualKey)
                say(input)
            }
        }
    }
    Box(
        Modifier.fillMaxSize().pointerInput(pad) {
            val touchpad = Touchpad(slop, pad)
            awaitEachGesture {
                rolling?.cancel()
                do {
                    val event = awaitPointerEvent()
                    val down = event.changes.filter { it.pressed }.sortedBy { it.id.value }
                    touchpad.touch(down.map { it.position }, event.changes.maxOf { it.uptimeMillis })
                    event.changes.forEach { it.consume() }
                } while (down.isNotEmpty())
            }
        }
    )
}

@Composable
private fun Keyboard(say: (ControlInput) -> Unit) {
    var value by remember { mutableStateOf(TextFieldValue(START, TextRange(START.length))) }
    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { focus.requestFocus() }
    val name = stringResource(R.string.control_keyboard)
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp), Arrangement.spacedBy(8.dp)) {
        BasicTextField(
            value,
            { new ->
                typed(value.text, new.text).forEach(say)
                // After the return key, or once even the start was deleted, it begins anew.
                val isOver = '\n' in new.text || !new.text.startsWith(START)
                value = if (isOver) TextFieldValue(START, TextRange(START.length)) else new
            },
            Modifier.fillMaxWidth().focusRequester(focus)
                .background(Color.White.copy(alpha = 0.12f), MaterialTheme.shapes.medium)
                .padding(14.dp)
                .semantics { contentDescription = name },
            textStyle = MaterialTheme.typography.bodyLarge.copy(color = Color.White),
            cursorBrush = SolidColor(MaterialTheme.berry.wave),
            maxLines = 2,
            // It types on the Mac, so the phone should neither change nor remember it.
            keyboardOptions = KeyboardOptions(KeyboardCapitalization.None, autoCorrectEnabled = false)
        )
        Row(Modifier.horizontalScroll(rememberScrollState()), Arrangement.spacedBy(8.dp)) {
            for ((key, label) in keys) {
                Panel(shape = CircleShape, onClick = { say(ControlInput.KeyPress(key)) }) {
                    Text(
                        label,
                        Modifier.background(Color.White.copy(alpha = 0.12f)).padding(18.dp, 12.dp),
                        color = Color.White,
                        style = MaterialTheme.typography.labelLarge
                    )
                }
            }
        }
    }
}

private val keys = listOf(
    Key.ESCAPE to "esc",
    Key.TAB to "tab",
    Key.LEFT to "←",
    Key.DOWN to "↓",
    Key.UP to "↑",
    Key.RIGHT to "→",
    Key.DELETE to "⌫",
    Key.RETURN to "⏎"
)

private const val SCROLL = 1.6f

/** How scrolling runs out: each picture a little slower, between these speeds in dp per second. */
private const val FRAME = 16L
private const val FADES = 0.955f
private const val FASTEST = 4000f
private const val SLOWEST = 30f

/** How far two fingers part for one step of the Mac's own zoom. */
private const val STEP = 1.25f

private fun Offset.coerce(most: Float): Offset = getDistance().let { if (it > most) this * (most / it) else this }
