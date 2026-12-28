package bringback.app

import android.graphics.SurfaceTexture
import android.util.Log
import android.view.Surface
import android.view.TextureView
import android.view.View
import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.spring
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.displayCutoutPadding
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.movableContentOf
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.LocalViewConfiguration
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
import bringback.link.Desk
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

/** Whether the Mac's own screen is black while this phone uses it. */
class Privacy(val isOn: Boolean, val choose: (Boolean) -> Unit)

/** The Mac on this phone. [line] gets its picture, and [say] tells it what the fingers do. */
@Composable
fun ControlPage(
    state: State,
    say: (ControlInput) -> Unit,
    line: () -> DisplayLine?,
    tools: DeskTools,
    unlock: () -> Unit,
    unlockMac: (String?) -> Unit,
    sound: SoundChoice,
    privacy: Privacy,
    sidebar: Sidebar,
    turn: () -> Unit,
    close: () -> Unit
) {
    Box(Modifier.fillMaxSize().background(Color.Black)) {
        when (state) {
            is State.Open -> Workplace(state, say, line, tools, sound, privacy, sidebar, turn, close)
            is State.Opening -> Waiting(if (state.isAsking) R.string.control_asking else null, null, close)
            is State.Locked -> Waiting(state.text, unlock, close)
            is State.MacLocked -> UnlockPage(state, unlockMac, privacy, close)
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
class Look {
    var pointer by mutableStateOf(Offset(0.5f, 0.5f))
    var zoom by mutableFloatStateOf(1f)

    /** Width over height, once the Mac has sent its first picture. */
    var shape by mutableFloatStateOf(1.6f)

    /** Which of the Mac's displays this is, and how many there are. */
    var display by mutableIntStateOf(0)
        private set
    var displays by mutableIntStateOf(1)

    fun show(display: Int) {
        this.display = display
        pointer = Offset(0.5f, 0.5f)
    }

    /** Closer step by step, and then back to everything. */
    fun closer() {
        zoom = when {
            zoom < 1.95f -> 2f
            zoom < 2.95f -> 3f
            zoom < 3.95f -> 4f
            else -> 1f
        }
    }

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

    /** What lies under [frame], or null if that is only the black around the picture. */
    fun area(frame: Rect, room: Size): Desk.Area? {
        val fit = fit(room)
        val shift = shift(room)
        fun across(at: Float) = (0.5f + (at - room.width / 2 - shift.x) / (fit.width * zoom)).coerceIn(0f, 1f)
        fun down(at: Float) = (0.5f + (at - room.height / 2 - shift.y) / (fit.height * zoom)).coerceIn(0f, 1f)
        val (left, top) = across(frame.left) to down(frame.top)
        val (width, height) = across(frame.right) - left to down(frame.bottom) - top
        return if (width > 0 && height > 0) Desk.Area(left, top, width, height) else null
    }
}

@Composable
private fun Workplace(
    open: State.Open,
    say: (ControlInput) -> Unit,
    line: () -> DisplayLine?,
    tools: DeskTools,
    sound: SoundChoice,
    privacy: Privacy,
    sidebar: Sidebar,
    turn: () -> Unit,
    close: () -> Unit
) {
    val held = remember { HeldKeys() }
    val press: (ControlInput) -> Unit = { say(held.with(it)) }
    var showsScreen by rememberSaveable { mutableStateOf(true) }
    var drawer by rememberSaveable { mutableStateOf<Drawer?>(null) }
    var isSnipping by remember { mutableStateOf(false) }
    val back = { drawer = if (drawer?.isInMore == true) Drawer.MORE else null }
    BackHandler(drawer != null, back)
    BackHandler(isSnipping) { isSnipping = false }
    BoxWithConstraints(Modifier.fillMaxSize().displayCutoutPadding().imePadding()) {
        val isWide = maxWidth > maxHeight
        // Upright, a whole Mac is as wide as a thumb is long. So it starts closer, and follows the pointer.
        val look = remember { Look() }
        LaunchedEffect(isWide) { look.zoom = if (isWide) 1f else 2f }
        val snip: (Desk.Area?) -> Unit = { area ->
            isSnipping = false
            tools.snip(look.display, area)
        }
        // Turning the phone moves the picture to another place. A new one would first have to connect again.
        val view = remember(open) {
            movableContentOf { modifier: Modifier ->
                Screen(modifier, open, look, showsScreen, line, press, snip.takeIf { isSnipping }, close)
            }
        }
        val bar: @Composable (Place) -> Unit = { place ->
            if (isSnipping) {
                SnipBar(place, { snip(null) }) { isSnipping = false }
            } else {
                Bar(place, drawer, { drawer = if (drawer == it) null else it }) {
                    drawer = null
                    // One has to see it to draw on it.
                    showsScreen = true
                    isSnipping = true
                }
            }
        }
        val signs: @Composable () -> Unit = {
            // Whoever has this on should not have to look for it.
            if (sound.microphone != Spot.MAC) {
                Round(R.drawable.ic_microphone, stringResource(R.string.sound_hears), true) { drawer = Drawer.SOUND }
            }
            if (privacy.isOn) {
                Round(R.drawable.ic_private, stringResource(R.string.tab_private), true) { drawer = Drawer.MORE }
            }
        }
        val next = { look.show((look.display + 1) % look.displays) }
        val viewTools = ViewTools(look.zoom, look.display, look.displays, look::closer, next, turn, close)
        val inside: @Composable (Drawer) -> Unit = { which ->
            Inside(which, held, tools, sound, press, {
                val hasSound = sound.microphone != Spot.MAC || sound.speaker != Spot.MAC
                MorePage(if (isWide) 2 else 3, privacy, hasSound, !showsScreen, { showsScreen = !it }) { drawer = it }
            }) { drawer = null }
        }
        if (isWide) {
            val room = maxWidth.value
            val goal = sidebar.shown(room, drawer != null)
            // It follows the finger at once, and otherwise the picture grows smoothly.
            val moves = if (sidebar.isMoving || isStill()) {
                snap()
            } else {
                spring<Float>(stiffness = Spring.StiffnessMediumLow)
            }
            val width by animateFloatAsState(goal, moves, label = "sidebar")
            Row {
                view(Modifier.weight(1f).fillMaxHeight())
                Grip(sidebar, room, drawer != null) { drawer = null }
                val side = Modifier.width(width.dp).fillMaxHeight().padding(0.dp, 10.dp, 10.dp, 10.dp)
                val now = drawer
                if (goal < Sidebar.LEAST) {
                    Column(side.verticalScroll(rememberScrollState()), Arrangement.spacedBy(2.dp)) {
                        if (!isSnipping) StripTop(viewTools)
                        for (key in held.now) HeldCap(key, held, Modifier.fillMaxWidth())
                        bar(Place.STRIP)
                        ViewRow(Place.STRIP, viewTools) { }
                        signs()
                    }
                } else if (now != null) {
                    DrawerPage(now, side, true, back, { drawer = null }) { inside(now) }
                } else {
                    Column(side.verticalScroll(rememberScrollState()), Arrangement.spacedBy(10.dp)) {
                        ViewRow(Place.LIST, viewTools) { }
                        Signs(held, signs)
                        bar(Place.LIST)
                    }
                }
            }
        } else {
            val most = maxHeight * 0.48f
            Column {
                ViewRow(Place.ROW, viewTools, signs)
                view(Modifier.weight(1f).fillMaxWidth())
                drawer?.let { now ->
                    val modifier = Modifier.fillMaxWidth().padding(8.dp, 8.dp, 8.dp, 0.dp).heightIn(max = most)
                    // Android's own keyboard already takes half of the screen.
                    DrawerPage(now, modifier, now != Drawer.TYPE, back, { drawer = null }) { inside(now) }
                }
                if (drawer != Drawer.TYPE && drawer != Drawer.KEYS && held.now.isNotEmpty()) {
                    Box(Modifier.padding(12.dp, 8.dp, 12.dp, 0.dp)) { Signs(held) { } }
                }
                bar(Place.ROW)
            }
        }
    }
}

/** Held keys, so that nobody wonders why the next letter does something else, and [signs]. */
@Composable
private fun Signs(held: HeldKeys, signs: @Composable () -> Unit) {
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        for (key in held.now) HeldCap(key, held)
        signs()
    }
}

/** While a frame is drawn, nothing else can be chosen. */
@Composable
private fun SnipBar(place: Place, whole: () -> Unit, cancel: () -> Unit) {
    val names = listOf(R.string.snip_whole, R.string.snip_cancel).map { stringResource(it) }
    if (place == Place.STRIP) {
        Slim(R.drawable.ic_snip, names[0], true, whole)
        Slim(R.drawable.ic_close, names[1], onClick = cancel)
        return
    }
    val all: @Composable (Modifier) -> Unit = {
        Cap(names[0], it, true, onClick = whole)
        Cap(names[1], it, onClick = cancel)
    }
    if (place == Place.ROW) {
        Row(Modifier.fillMaxWidth().padding(12.dp, 14.dp), Arrangement.spacedBy(10.dp)) { all(Modifier.weight(1f)) }
    } else {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) { all(Modifier.fillMaxWidth()) }
    }
}

@Composable
private fun Inside(
    drawer: Drawer,
    held: HeldKeys,
    tools: DeskTools,
    sound: SoundChoice,
    press: (ControlInput) -> Unit,
    more: @Composable () -> Unit,
    close: () -> Unit
) {
    when (drawer) {
        Drawer.APPS -> OpenApps(tools, close)
        Drawer.MENU -> AppMenus(tools, close)
        Drawer.KEYS -> Box(Modifier.verticalScroll(rememberScrollState())) { MacKeys(held, press) }
        Drawer.TYPE -> Keyboard(held, press)
        Drawer.SHORTCUTS -> Shortcuts(press)
        Drawer.SOUND -> Box(Modifier.verticalScroll(rememberScrollState())) { SoundPage(sound) }
        Drawer.MORE -> more()
    }
}

/** The Mac itself, or an empty trackpad. */
@Composable
private fun Screen(
    modifier: Modifier,
    open: State.Open,
    look: Look,
    showsScreen: Boolean,
    line: () -> DisplayLine?,
    say: (ControlInput) -> Unit,
    /** Only while a frame is to be drawn. */
    snip: ((Desk.Area) -> Unit)?,
    close: () -> Unit
) {
    // Pointer and keyboard may work all the same.
    var isAllowed by remember(showsScreen) { mutableStateOf(true) }
    val hasScreen = showsScreen && isAllowed
    BoxWithConstraints(modifier.clipToBounds(), Alignment.Center) {
        val room = with(LocalDensity.current) { Size(maxWidth.toPx(), maxHeight.toPx()) }
        if (hasScreen) {
            Picture(open, look, room, line) { end ->
                when {
                    end == DisplayLine.End.NOT_ALLOWED -> isAllowed = false
                    // Somebody may have unplugged it.
                    look.display != 0 && end == DisplayLine.End.OVER -> look.show(0)
                    else -> close()
                }
            }
            PointerRing(look, room)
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
        if (snip != null && hasScreen) SnipFrame(look, room, snip) else Fingers(look, room, hasScreen, say)
    }
}

/**
 * The Mac leaves its pointer out of the picture, because there it would follow the finger only once the picture has
 * arrived. This one moves with it. The ring makes it easy to find on a phone.
 */
@Composable
private fun PointerRing(look: Look, room: Size) {
    val color = MaterialTheme.berry.wave
    Canvas(Modifier.fillMaxSize()) {
        val fit = look.fit(room)
        val shift = look.shift(room)
        val at = Offset(
            center.x + shift.x + (look.pointer.x - 0.5f) * fit.width * look.zoom,
            center.y + shift.y + (look.pointer.y - 0.5f) * fit.height * look.zoom
        )
        drawCircle(Color.Black.copy(alpha = 0.5f), 17.dp.toPx(), at, style = Stroke(5.dp.toPx()))
        drawCircle(color, 17.dp.toPx(), at, style = Stroke(2.5.dp.toPx()))
        val arrow = Path().apply {
            for ((index, point) in ARROW.withIndex()) {
                val (x, y) = at + point * 1.dp.toPx()
                if (index == 0) moveTo(x, y) else lineTo(x, y)
            }
            close()
        }
        drawPath(arrow, Color.White, style = Stroke(3.dp.toPx(), join = StrokeJoin.Round))
        drawPath(arrow, Color.Black)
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
    val source = remember(open, look.display) { Source(open, look, line, scope, ended) }
    DisposableEffect(source) { onDispose(source::stop) }
    val fit = look.fit(room)
    val name = stringResource(R.string.control_screen)
    with(LocalDensity.current) {
        // Another display needs another connection, and a view that has nothing on it yet.
        key(source) {
            AndroidView(
                { context -> TextureView(context).also(source::showOn) },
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
}

/** Gets the picture for as long as there is something to draw it on. */
private class Source(
    private val open: State.Open,
    private val look: Look,
    private val line: () -> DisplayLine?,
    private val scope: CoroutineScope,
    private val ended: (DisplayLine.End) -> Unit
) : TextureView.SurfaceTextureListener {
    private var holding: DisplayLine? = null
    private var isStopped = false
    private val display = look.display

    /** Where the Mac draws while the view is on its way to another place. */
    private var waiting: SurfaceTexture? = null

    /**
     * Turning the phone takes [view] off the window and puts it back somewhere else. Android throws away what it draws
     * on then, and the picture would stay black.
     */
    fun showOn(view: TextureView) {
        view.surfaceTextureListener = this
        view.addOnAttachStateChangeListener(object : View.OnAttachStateChangeListener {
            override fun onViewAttachedToWindow(attached: View) {
                waiting?.let(view::setSurfaceTexture)
                waiting = null
            }

            override fun onViewDetachedFromWindow(detached: View) = Unit
        })
    }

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
        val surface = Surface(texture)

        /** Null if this phone could not draw it. */
        fun show(room: PictureRoom): DisplayLine.End? = try {
            val screen = DisplayLine.Screen(room.width, room.height, address.isFar, display)
            MacPicture(surface, room.width, min(room.height, room.width * 2 / 3), { width, height ->
                texture.setDefaultBufferSize(width, height)
                if (!isStopped) look.shape = width.toFloat() / height
            }).use { holding.hold(address, screen, open.token, { look.displays = it }, it::take) }
        } catch (error: RuntimeException) {
            Log.w("Control", "Could not draw the Mac with $room", error)
            null
        } catch (error: IOException) {
            Log.w("Control", "Lost the Mac", error)
            DisplayLine.End.LOST
        }
        return try {
            // A phone may promise more than it can do.
            PictureRoom.all().firstNotNullOfOrNull { if (isStopped) null else show(it) } ?: DisplayLine.End.LOST
        } finally {
            surface.release()
        }
    }

    fun stop() {
        isStopped = true
        holding?.hangUp()
        waiting?.release()
        waiting = null
    }

    override fun onSurfaceTextureSizeChanged(texture: SurfaceTexture, width: Int, height: Int) = Unit

    /** True if Android may throw it away. */
    override fun onSurfaceTextureDestroyed(texture: SurfaceTexture): Boolean {
        if (!isStopped) waiting = texture
        return isStopped
    }

    override fun onSurfaceTextureUpdated(texture: SurfaceTexture) = Unit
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
                // Somebody may have moved the Mac's own mouse. It has to happen where the ring is.
                if (hasScreen && input !is ControlInput.Gesture) say(ControlInput.Place(look.pointer.x, look.pointer.y))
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
private fun Keyboard(held: HeldKeys, say: (ControlInput) -> Unit) {
    var value by remember { mutableStateOf(TextFieldValue(START, TextRange(START.length))) }
    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { focus.requestFocus() }
    val name = stringResource(R.string.control_keyboard)
    Column(Modifier.fillMaxWidth(), Arrangement.spacedBy(8.dp)) {
        BasicTextField(
            value,
            { new ->
                // With ⌘, a letter is a command and no text, so it does not stay in the field.
                val isCommand = held.now.isNotEmpty() && new.text != value.text
                typed(value.text, new.text).forEach(say)
                // After the return key, or once even the start was deleted, it begins anew.
                val isOver = isCommand || '\n' in new.text || !new.text.startsWith(START)
                value = if (isOver) TextFieldValue(START, TextRange(START.length)) else new
            },
            Modifier.fillMaxWidth().focusRequester(focus)
                .background(KEY, MaterialTheme.shapes.medium)
                .padding(14.dp)
                .semantics { contentDescription = name },
            textStyle = MaterialTheme.typography.bodyLarge.copy(color = Color.White),
            cursorBrush = SolidColor(MaterialTheme.berry.wave),
            maxLines = 2,
            // It types on the Mac, so the phone should neither change nor remember it.
            keyboardOptions = KeyboardOptions(KeyboardCapitalization.None, autoCorrectEnabled = false)
        )
        HeldRow(held)
        Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(8.dp)) {
            for ((key, label) in nextToLetters) Cap(label, Modifier.weight(1f)) { say(ControlInput.KeyPress(key)) }
        }
    }
}

private val nextToLetters = listOf(
    Key.ESCAPE to "esc",
    Key.TAB to "tab",
    Key.LEFT to "←",
    Key.DOWN to "↓",
    Key.UP to "↑",
    Key.RIGHT to "→"
)

/** The pointer of a Mac in dp, beginning at its tip. */
private val ARROW = listOf(
    Offset(0f, 0f),
    Offset(0f, 17f),
    Offset(4f, 13.4f),
    Offset(6.7f, 19.5f),
    Offset(9.4f, 18.3f),
    Offset(6.8f, 12.4f),
    Offset(12f, 12.4f)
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
