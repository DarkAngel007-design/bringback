package bringback.app

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.State
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import kotlin.math.sin
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.flow.first

/**
 * How the small things float: each is on a soft spring to its own place, and that place sways. A
 * finger pushes them away. All lengths are in dp, so it feels the same on every screen.
 */
class Drift(private val places: List<Offset>) {
    private var time = 0f
    private val at = Array(places.size) { MIDDLE }
    private val speed = Array(places.size) { Offset.Zero }
    private val turn = FloatArray(places.size)

    /** Offsets from the place in the list, which is given in shares of the width and height. */
    fun place(index: Int): Offset = at[index]

    /** In degrees. */
    fun turn(index: Int): Float = turn[index]

    /** Puts everything where it belongs, for people who want no movement. */
    fun settle(width: Float, height: Float) {
        places.forEachIndexed { index, share -> at[index] = Offset(share.x * width, share.y * height) }
    }

    /** They come out of the middle, where the big button is. */
    fun start(width: Float, height: Float) = at.fill(Offset(width / 2, height / 2))

    /** Returns the ones that a finger touches. [pace] slows the swaying down until it rests. */
    fun step(seconds: Float, width: Float, height: Float, finger: Offset?, lean: Offset, pace: Float = 1f): List<Int> {
        time += seconds * pace
        val touched = mutableListOf<Int>()
        places.forEachIndexed { index, share ->
            val sway =
                Offset(sin(time * (0.5f + index * 0.07f) + index * 2f), sin(time * (0.7f - index * 0.05f) + index))
            // Those further in front lean more.
            val home = Offset(share.x * width, share.y * height) + sway * SWAY + lean * (0.5f + index % 3 * 0.4f)
            var push = (home - at[index]) * PULL - speed[index] * DRAG
            if (finger != null) {
                val away = at[index] - finger
                val far = away.getDistance()
                if (far < REACH) {
                    val direction = if (far < 1f) Offset(0f, -1f) else away / far
                    push += direction * (POKE * (1 - far / REACH))
                    if (far < TOUCH) touched += index
                }
            }
            speed[index] += push * seconds
            at[index] += speed[index] * seconds
            turn[index] = sin(time * 0.6f + index * 1.7f) * 9 + (speed[index].x * 0.12f).coerceIn(-40f, 40f)
        }
        return touched
    }

    companion object {
        private val MIDDLE = Offset.Zero
        private const val SWAY = 9f
        private const val PULL = 20f
        private const val DRAG = 3.4f
        private const val REACH = 110f
        private const val TOUCH = 30f
        private const val POKE = 5200f
    }
}

private class Thing(val icon: Int, val color: Int, val side: Int, val x: Float, val y: Float)

private val things = listOf(
    Thing(R.drawable.ic_photos, 0, 46, 0.80f, 0.16f),
    Thing(R.drawable.ic_music, 2, 38, 0.10f, 0.40f),
    Thing(R.drawable.ic_heart, 0, 34, 0.93f, 0.36f),
    Thing(R.drawable.ic_link, 1, 40, 0.90f, 0.60f),
    Thing(R.drawable.ic_play, 1, 34, 0.55f, 0.27f),
    Thing(R.drawable.ic_file, 2, 42, 0.13f, 0.63f)
)

/**
 * Small things you could send, floating around the big shape. They only decorate, so a screen reader
 * does not mention them. They rest after a while without a touch, to save the battery.
 */
@Composable
fun Floaters(finger: State<Offset?>, isWide: Boolean, width: Float, height: Float) {
    val isStill = isStill()
    val drift = remember(isWide) {
        // On its side, the shape and the light are in the right half.
        Drift(things.map { if (isWide) Offset(0.54f + it.x * 0.44f, 0.04f + it.y * 1.2f) else Offset(it.x, it.y) })
    }
    var frame by remember { mutableIntStateOf(0) }
    val lean = rememberLean()
    val feel = LocalHapticFeedback.current
    val density = LocalDensity.current.density
    val owner = LocalLifecycleOwner.current
    LaunchedEffect(drift, width, height) {
        if (isStill) {
            drift.settle(width, height)
            frame++
            return@LaunchedEffect
        }
        drift.start(if (isWide) width * 1.52f else width, height)
        owner.lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            var touched = emptyList<Int>()
            while (true) {
                var last = withFrameNanos { it }
                var quiet = 0f
                while (quiet < REST) {
                    withFrameNanos { now ->
                        // After a pause, go on from here and do not jump.
                        val seconds = ((now - last) / 1e9f).coerceAtMost(0.033f)
                        last = now
                        val at = finger.value?.div(density)
                        quiet = if (at == null) quiet + seconds else 0f
                        val pace = ((REST - quiet) / 6).coerceAtMost(1f)
                        val before = touched
                        touched = drift.step(seconds, width, height, at, lean.value, pace)
                        if (touched.any { it !in before }) feel.performHapticFeedback(HapticFeedbackType.SegmentTick)
                        frame++
                    }
                }
                snapshotFlow { finger.value }.first { it != null }
            }
        }
    }
    val berry = MaterialTheme.berry
    val colors = listOf(berry.photos, berry.files, berry.copied)
    val icons = things.map { painterResource(it.icon) }
    Spacer(
        Modifier.fillMaxSize().drawWithCache {
            val shapes = things.map { wave(Size(it.side.dp.toPx(), it.side.dp.toPx()), bumps = 9, depth = 0.07f) }
            val ink = ColorFilter.tint(berry.onColor)
            onDrawBehind {
                // Reading it here draws again for each step, and nothing more than that.
                if (frame == 0) return@onDrawBehind
                things.forEachIndexed { index, thing ->
                    val side = thing.side.dp.toPx()
                    val place = drift.place(index) * density
                    translate(place.x - side / 2, place.y - side / 2) {
                        rotate(drift.turn(index), Offset(side / 2, side / 2)) {
                            drawPath(shapes[index], colors[thing.color])
                            translate(side * 0.24f, side * 0.24f) {
                                with(icons[index]) { draw(Size(side * 0.52f, side * 0.52f), colorFilter = ink) }
                            }
                        }
                    }
                }
            }
        }
    )
}

/** Without a touch, in seconds. */
private const val REST = 50f

/** Where things slide when the person tilts the phone. Android needs no permission for this. */
@Composable
private fun rememberLean(): State<Offset> {
    val lean = remember { mutableStateOf(Offset.Zero) }
    val context = LocalContext.current
    val owner = LocalLifecycleOwner.current
    LaunchedEffect(owner) {
        val sensors = context.getSystemService(Context.SENSOR_SERVICE) as SensorManager
        val gravity = sensors.getDefaultSensor(Sensor.TYPE_GRAVITY) ?: return@LaunchedEffect
        owner.lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            var usual: Offset? = null
            val listener = object : SensorEventListener {
                override fun onSensorChanged(event: SensorEvent) {
                    val now = Offset(-event.values[0], event.values[1])
                    // How the phone is held becomes the new normal after a moment.
                    val base = usual?.let { it + (now - it) * 0.02f } ?: now
                    usual = base
                    val by = (now - base) * 8f
                    lean.value = Offset(by.x.coerceIn(-36f, 36f), by.y.coerceIn(-36f, 36f))
                }

                override fun onAccuracyChanged(sensor: Sensor, accuracy: Int) = Unit
            }
            sensors.registerListener(listener, gravity, SensorManager.SENSOR_DELAY_UI)
            try {
                awaitCancellation()
            } finally {
                sensors.unregisterListener(listener)
            }
        }
    }
    return lean
}
