package bringback.app

import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.VectorConverter
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.absoluteOffset
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Which of the two the person holds. The other one gives way a little. */
enum class Held { PHONE, MAC }

/** How much longer the cord is than usual, in shares of what it can take. At 1 it snaps. */
fun strain(pull: Offset, held: Held, usual: Float, limit: Float): Float {
    val more = pull * (1 + GIVES_WAY) * if (held == Held.MAC) 1f else -1f
    return (((Offset(usual, 0f) + more).getDistance() - usual) / (limit * (1 + GIVES_WAY))).coerceIn(0f, 1f)
}

private val HALF_WAY = 80.dp
private val SIDE = 144.dp

/** How far to pull before the cord snaps. Too far to happen by accident. */
private val LIMIT = 92.dp

/** The phone and the Mac on a cord. [pull] is how far the one that is [held] was moved. */
@Composable
private fun BoxScope.Bond(pull: () -> Offset, strain: () -> Float, isSnapped: Boolean, held: Held = Held.MAC) {
    val berry = MaterialTheme.berry
    val alarm = MaterialTheme.colorScheme.error
    val half = with(LocalDensity.current) { HALF_WAY.toPx() }
    val phonePlace = { Offset(-half, 0f) + pull() * if (held == Held.PHONE) 1f else -GIVES_WAY }
    val macPlace = { Offset(half, 0f) + pull() * if (held == Held.MAC) 1f else -GIVES_WAY }
    if (!isSnapped) {
        Canvas(Modifier.matchParentSize()) {
            val from = center + phonePlace()
            val to = center + macPlace()
            val tight = strain()
            // It hangs a little, and is straight when it is about to snap.
            val low = Offset((from.x + to.x) / 2, (from.y + to.y) / 2 + 116.dp.toPx() * (1 - tight))
            val cord = Path().apply {
                moveTo(from.x, from.y)
                quadraticTo(low.x, low.y, to.x, to.y)
            }
            val thick = (12 - 8 * tight).dp.toPx()
            drawPath(cord, lerp(berry.ring, alarm, tight), style = Stroke(thick, cap = StrokeCap.Round))
        }
    }
    Device(R.drawable.ic_phone, berry.wave, Modifier.align(Alignment.Center).placed(phonePlace, strain))
    Device(R.drawable.ic_laptop, berry.files, Modifier.align(Alignment.Center).placed(macPlace, strain))
}

/** Moves without working out the rest of the screen again, and trembles when the cord is tight. */
private fun Modifier.placed(place: () -> Offset, strain: () -> Float) = absoluteOffset {
    place().let { IntOffset(it.x.roundToInt(), it.y.roundToInt()) }
}.graphicsLayer {
    val tight = strain()
    rotationZ = if (tight < 0.35f) 0f else sin(place().getDistance() * 0.35f) * 7 * tight
}

@Composable
private fun Device(icon: Int, color: Color, modifier: Modifier) {
    Box(modifier.size(SIDE).background(color, Waves), Alignment.Center) {
        Icon(painterResource(icon), null, Modifier.size(68.dp), tint = MaterialTheme.berry.onColor)
    }
}

/** Right after pairing: the two fly together and hold on to each other. */
@Composable
fun JustPaired(done: () -> Unit) {
    BackHandler(onBack = done)
    val isStill = isStill()
    val gap = with(LocalDensity.current) { 260.dp.toPx() }
    val apart = remember { Animatable(if (isStill) 0f else 1f) }
    var isTogether by remember { mutableStateOf(isStill) }
    val feel = LocalHapticFeedback.current
    LaunchedEffect(Unit) {
        delay(180)
        launch {
            delay(260)
            isTogether = true
            feel.performHapticFeedback(HapticFeedbackType.Confirm)
        }
        apart.animateTo(0f, bouncy())
    }
    Stage(
        above = {
            Text(
                stringResource(R.string.joined_title),
                Modifier.padding(top = 12.dp).popIn(2).semantics { heading() },
                style = MaterialTheme.typography.headlineLarge
            )
        },
        below = {
            Column(Modifier.popIn(6), Arrangement.spacedBy(20.dp)) {
                Text(stringResource(R.string.joined_text), style = MaterialTheme.typography.bodyLarge)
                BigButton(stringResource(R.string.lets_go), done)
            }
        }
    ) {
        Box(Modifier.fillMaxWidth().height(280.dp)) {
            // Both sides come in from outside, so the phone moves as far as the Mac.
            val move = { Offset(apart.value * gap, 0f) }
            Bond({ move() }, { 0f }, isSnapped = !isTogether)
            if (isTogether) Confetti(Modifier.matchParentSize())
        }
    }
}

/** About the paired Mac. To unpair, the person pulls the two apart until the cord snaps. */
@Composable
fun MyMac(close: () -> Unit, unpair: () -> Unit) {
    val app = LocalContext.current.bringback
    val isWaiting by app.isWaiting.collectAsStateWithLifecycle()
    var isSnapped by remember { mutableStateOf(false) }
    var isSure by remember { mutableStateOf(false) }
    val pull = remember { Animatable(Offset.Zero, Offset.VectorConverter) }
    val scope = rememberCoroutineScope()
    val feel = LocalHapticFeedback.current
    val limit = with(LocalDensity.current) { LIMIT.toPx() }
    val usual = with(LocalDensity.current) { HALF_WAY.toPx() * 2 }
    var held by remember { mutableStateOf(Held.MAC) }

    suspend fun snap() {
        if (isSnapped) return
        isSnapped = true
        feel.performHapticFeedback(HapticFeedbackType.Reject)
        val way = if (pull.value.getDistance() < 1f) Offset(1f, 0f) else pull.value / pull.value.getDistance()
        // Off they fly. Then it is time to say it, before the screen to pair again comes.
        pull.animateTo(way * limit * 8f, tween(620))
        delay(500)
        unpair()
    }

    BackHandler(enabled = !isSnapped, onBack = close)
    LaunchedEffect(isSure) {
        if (!isSure) return@LaunchedEffect
        delay(5000)
        isSure = false
    }
    Stage(
        above = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                // Keeps its place, so nothing jumps while the two fly off.
                IconButton(close, Modifier.offset(x = (-12).dp), enabled = !isSnapped) {
                    val color = MaterialTheme.colorScheme.onSurface.copy(alpha = if (isSnapped) 0f else 1f)
                    Icon(painterResource(R.drawable.ic_back), stringResource(R.string.back), tint = color)
                }
                Text(
                    stringResource(if (isSnapped) R.string.snapped_title else R.string.my_mac_title),
                    Modifier.popIn().semantics {
                        heading()
                        liveRegion = LiveRegionMode.Polite
                    },
                    style = MaterialTheme.typography.headlineLarge
                )
                if (!isSnapped) {
                    // Trouble comes first. Where files land can wait.
                    val state = app.connection?.state?.collectAsStateWithLifecycle()?.value
                    val text = when {
                        state is StayConnected.State.Trouble -> state.help()
                        isWaiting -> R.string.waiting_text
                        else -> R.string.my_mac_text
                    }
                    Text(
                        stringResource(text, stringResource(R.string.app_name)),
                        Modifier.popIn(1),
                        style = MaterialTheme.typography.bodyLarge,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
            }
        },
        below = {
            // Fades, and keeps its place, so nothing jumps while the two fly off.
            val shown by animateFloatAsState(if (isSnapped) 0f else 1f, label = "words")
            Column(Modifier.popIn(3).graphicsLayer { alpha = shown }, Arrangement.spacedBy(12.dp)) {
                if (isWaiting) {
                    BigButton(stringResource(R.string.use_this_phone)) { scope.launch { app.takeTurn() } }
                    Spacer(Modifier.height(8.dp))
                }
                Text(stringResource(R.string.pull_title), style = MaterialTheme.typography.titleLarge)
                Text(
                    stringResource(R.string.pull_text),
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
                // For everyone who cannot or does not want to drag.
                val leave = {
                    if (!isSure) {
                        isSure = true
                    } else if (!isSnapped) {
                        held = Held.MAC
                        scope.launch {
                            pull.animateTo(Offset(limit, 0f), tween(700))
                            snap()
                        }
                    }
                }
                val name = stringResource(if (isSure) R.string.unpair_sure else R.string.unpair)
                // While it waits, there is something better to do here.
                if (isWaiting) QuietButton(name, leave) else BigButton(name, leave)
            }
        }
    ) {
        Box(
            Modifier.fillMaxWidth().height(280.dp).pointerInput(Unit) {
                coroutineScope {
                    var at = Offset.Zero
                    var step = 0
                    val letGo = { if (!isSnapped) launch { pull.animateTo(Offset.Zero, bouncy()) } }
                    detectDragGestures(
                        onDragStart = {
                            held = if (it.x < size.width / 2) Held.PHONE else Held.MAC
                            at = Offset.Zero
                        },
                        onDragEnd = { letGo() },
                        onDragCancel = { letGo() }
                    ) { change, by ->
                        change.consume()
                        if (isSnapped) return@detectDragGestures
                        // The tighter the cord, the harder it is to pull.
                        at += by * (1 - 0.4f * strain(at, held, usual, limit))
                        val tight = strain(at, held, usual, limit)
                        launch { if (!isSnapped) pull.snapTo(at) }
                        val now = (tight * 9).toInt()
                        if (now != step) feel.performHapticFeedback(HapticFeedbackType.SegmentFrequentTick)
                        step = now
                        // Not in this scope: it must go on when the finger leaves the screen.
                        if (tight >= 1f) scope.launch { snap() }
                    }
                }
            }
        ) {
            Bond(
                pull = { pull.value },
                strain = { if (isSnapped) 0f else strain(pull.value, held, usual, limit) },
                isSnapped = isSnapped,
                held = held
            )
        }
    }
}

private const val GIVES_WAY = 0.35f
