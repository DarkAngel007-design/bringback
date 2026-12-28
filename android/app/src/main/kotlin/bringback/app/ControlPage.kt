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
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.displayCutoutPadding
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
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
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.selected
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
private class Look {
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
}

/** What is open below the picture, or next to it. */
private enum class Drawer { APPS, MENU, KEYS, TYPE, SOUND }

/** How the buttons lie: above and below the picture, beside it, or beside it one below the other. */
private enum class Place { ROW, GRID, STRIP }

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
    BackHandler(drawer != null) { drawer = null }
    BoxWithConstraints(Modifier.fillMaxSize().displayCutoutPadding().imePadding()) {
        val isWide = maxWidth > maxHeight
        // Upright, a whole Mac is as wide as a thumb is long. So it starts closer, and follows the pointer.
        val look = remember { Look() }
        LaunchedEffect(isWide) { look.zoom = if (isWide) 1f else 2f }
        // Turning the phone moves the picture to another place. A new one would first have to connect again.
        val view = remember(open) {
            movableContentOf { modifier: Modifier -> Screen(modifier, open, look, showsScreen, line, press, close) }
        }
        val tabs: @Composable (Place) -> Unit = { place ->
            Tabs(place, look, showsScreen, drawer, { showsScreen = !showsScreen }) {
                drawer =
                    it.takeIf { drawer != it }
            }
        }
        val edge: @Composable (Place) -> Unit = {
            val openSound = { drawer = Drawer.SOUND.takeIf { drawer != it } }
            Edge(it, sound, drawer == Drawer.SOUND, openSound, privacy, turn, close)
        }
        if (isWide) {
            val room = maxWidth.value
            val goal = sidebar.shown(room, drawer != null)
            // It follows the finger at once, and otherwise the picture grows smoothly.
            val moves = if (sidebar.isMoving ||
                isStill()
            ) {
                snap()
            } else {
                spring<Float>(stiffness = Spring.StiffnessMediumLow)
            }
            val width by animateFloatAsState(goal, moves, label = "sidebar")
            Row {
                view(Modifier.weight(1f).fillMaxHeight())
                Grip(sidebar, room, drawer != null) { drawer = null }
                val side = Modifier.width(width.dp).fillMaxHeight().padding(0.dp, 10.dp, 10.dp, 10.dp)
                if (goal < Sidebar.LEAST) {
                    Column(side.verticalScroll(rememberScrollState()), Arrangement.spacedBy(4.dp)) {
                        for (key in held.now) HeldCap(key, held, Modifier.fillMaxWidth())
                        edge(Place.STRIP)
                        tabs(Place.STRIP)
                    }
                } else {
                    Column(side, Arrangement.spacedBy(8.dp)) {
                        edge(Place.GRID)
                        tabs(Place.GRID)
                        val content = Modifier.weight(1f)
                        if (drawer == null) {
                            Box(content.verticalScroll(rememberScrollState())) { Actions(held, true, press) }
                        } else {
                            Box(content) { Inside(drawer, held, tools, sound, press) { drawer = null } }
                        }
                    }
                }
            }
        } else {
            val most = maxHeight * 0.46f
            Column {
                Box(Modifier.padding(12.dp, 8.dp)) { edge(Place.ROW) }
                view(Modifier.weight(1f).fillMaxWidth())
                if (drawer != null) {
                    Box(Modifier.fillMaxWidth().heightIn(max = most).padding(12.dp, 10.dp, 12.dp, 0.dp)) {
                        Inside(drawer, held, tools, sound, press) { drawer = null }
                    }
                }
                Box(Modifier.padding(top = 10.dp)) { Actions(held, false, press) }
                tabs(Place.ROW)
            }
        }
    }
}

@Composable
private fun Inside(
    drawer: Drawer?,
    held: HeldKeys,
    tools: DeskTools,
    sound: SoundChoice,
    press: (ControlInput) -> Unit,
    close: () -> Unit
) {
    when (drawer) {
        Drawer.APPS -> OpenApps(tools, close)
        Drawer.MENU -> AppMenus(tools, close)
        Drawer.KEYS -> Box(Modifier.verticalScroll(rememberScrollState())) { MacKeys(held, press) }
        Drawer.TYPE -> Keyboard(held, press)
        Drawer.SOUND -> Box(Modifier.verticalScroll(rememberScrollState())) { SoundPage(sound) }
        null -> Unit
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
        Fingers(look, room, hasScreen, say)
    }
}

/** Beside the picture and never on it, because everything there belongs to the Mac. */
@Composable
private fun Edge(
    place: Place,
    sound: SoundChoice,
    isSoundOpen: Boolean,
    openSound: () -> Unit,
    privacy: Privacy,
    turn: () -> Unit,
    close: () -> Unit
) {
    // The microphone matters most, because it hears the person.
    val icon = if (sound.isMicrophone) R.drawable.ic_microphone else R.drawable.ic_volume
    val names = listOf(R.string.control_close, R.string.tab_sound, R.string.control_rotate).map { stringResource(it) }
    val hidden = stringResource(R.string.tab_private)
    val hide = { privacy.choose(!privacy.isOn) }
    val all = listOf<@Composable (Modifier) -> Unit>(
        { Tab(R.drawable.ic_close, names[0], false, it, close) },
        { Tab(icon, names[1], isSoundOpen, it, openSound) },
        { Tab(R.drawable.ic_private, hidden, privacy.isOn, it, hide) },
        { Tab(R.drawable.ic_rotate, names[2], false, it, turn) }
    )
    if (place == Place.STRIP) {
        for (tab in all) tab(Modifier.fillMaxWidth())
    } else if (place == Place.GRID) {
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) { for (tab in all) tab(Modifier.weight(1f)) }
    } else {
        Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween) {
            EdgeButton(R.drawable.ic_close, names[0], onClick = close)
            EdgeButton(icon, names[1], isSoundOpen, openSound)
            EdgeButton(R.drawable.ic_private, hidden, privacy.isOn, hide)
            EdgeButton(R.drawable.ic_rotate, names[2], onClick = turn)
        }
    }
}

@Composable
private fun EdgeButton(icon: Int, name: String, isOn: Boolean = false, onClick: () -> Unit) {
    val ink = if (isOn) MaterialTheme.berry.onColor else Color.White
    Row(
        Modifier.heightIn(min = 48.dp).clip(CircleShape).background(if (isOn) MaterialTheme.berry.wave else KEY)
            .clickable(role = Role.Button, onClick = onClick)
            .padding(horizontal = 11.dp),
        Arrangement.spacedBy(6.dp),
        Alignment.CenterVertically
    ) {
        Icon(painterResource(icon), null, Modifier.size(20.dp), ink)
        Text(name, color = ink, style = MaterialTheme.typography.labelLarge, maxLines = 1)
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

/** What to open, with words, because pictures alone would have to be learned. */
@Composable
private fun Tabs(
    place: Place,
    look: Look,
    showsScreen: Boolean,
    drawer: Drawer?,
    changeScreen: () -> Unit,
    open: (Drawer) -> Unit
) {
    val zoom: @Composable (Modifier) -> Unit = { modifier ->
        val text = stringResource(R.string.tab_zoom, look.zoom)
        // Not as if it were open, or it would draw the eye away from what is.
        Tab(R.drawable.ic_zoom, text, false, modifier) { look.closer() }
    }
    val pad: @Composable (Modifier) -> Unit = {
        Tab(R.drawable.ic_pointer, stringResource(R.string.tab_pad), !showsScreen, it, changeScreen)
    }
    val rest = listOf(
        Triple(Drawer.APPS, R.drawable.ic_apps, R.string.tab_apps),
        Triple(Drawer.MENU, R.drawable.ic_menu, R.string.tab_menu),
        Triple(Drawer.KEYS, R.drawable.ic_command, R.string.tab_keys),
        Triple(Drawer.TYPE, R.drawable.ic_keyboard, R.string.tab_type)
    ).map { (which, icon, name) ->
        @Composable { modifier: Modifier ->
            Tab(icon, stringResource(name), drawer == which, modifier) { open(which) }
        }
    }
    val next: @Composable (Modifier) -> Unit = {
        Tab(R.drawable.ic_displays, stringResource(R.string.tab_display, look.display + 1), false, it) {
            look.show((look.display + 1) % look.displays)
        }
    }
    val all = rest + listOf(zoom, pad) + listOfNotNull(next.takeIf { look.displays > 1 })
    if (place == Place.STRIP) {
        // The strip scrolls, so what changes the picture comes first.
        for (tab in all.drop(6) + all.take(6)) tab(Modifier.fillMaxWidth())
    } else if (place == Place.GRID) {
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            for (row in all.chunked(3)) {
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    for (tab in row) tab(Modifier.weight(1f))
                    if (row.size < 3) Spacer(Modifier.weight(3f - row.size))
                }
            }
        }
    } else if (all.size > 6) {
        // The words are not equally long, and seven equal parts would be too narrow for the longest.
        Row(Modifier.fillMaxWidth().padding(8.dp), Arrangement.SpaceBetween) {
            for (tab in all) tab(Modifier.widthIn(min = 44.dp))
        }
    } else {
        Row(Modifier.fillMaxWidth().padding(8.dp), Arrangement.spacedBy(4.dp)) {
            for (tab in all) tab(Modifier.weight(1f))
        }
    }
}

@Composable
private fun Tab(icon: Int, name: String, isOn: Boolean, modifier: Modifier, onClick: () -> Unit) {
    val berry = MaterialTheme.berry
    val ink = if (isOn) berry.onColor else Color.White
    Column(
        modifier.clip(RoundedCornerShape(16.dp)).background(if (isOn) berry.wave else Color.Transparent)
            .clickable(role = Role.Tab, onClick = onClick)
            .semantics { selected = isOn }
            .padding(vertical = 8.dp),
        Arrangement.spacedBy(3.dp),
        Alignment.CenterHorizontally
    ) {
        Icon(painterResource(icon), null, Modifier.size(24.dp), ink)
        Text(name, color = ink, style = MaterialTheme.typography.labelMedium, maxLines = 1)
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
