package bringback.app

import android.content.Intent
import android.provider.Settings
import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalActivity
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import bringback.app.RemoteModel.Problem
import bringback.app.RemoteModel.Screen
import bringback.link.Job
import bringback.link.JobState
import bringback.link.RemoteAction
import bringback.link.RemoteState
import kotlin.math.roundToInt

/** The Mac in the hand, after a finger or the PIN. */
@Composable
fun RemotePage(model: RemoteModel, close: () -> Unit) {
    val screen by model.screen.collectAsStateWithLifecycle()
    val job by model.job.collectAsStateWithLifecycle()
    val jobState by LocalContext.current.bringback.jobState.collectAsStateWithLifecycle()
    val isWaiting = jobState == JobState.AWAITING_APPROVAL
    // From the open controls back to the page before, and only from there to another tab.
    BackHandler { if (model.screen.value is Screen.Open) model.lock() else close() }
    // Locked again at the first sign of leaving. Android says "stopped" up to a second later, and whoever
    // comes back in that time would find it open. The question for the finger covers this screen too, so
    // not while it is still locked.
    val activity = LocalActivity.current
    LifecycleResumeEffect(model) {
        onPauseOrDispose {
            // Turning the phone also pauses it, and nobody has left then.
            val isTurning = activity?.isChangingConfigurations == true
            if (model.screen.value is Screen.Open && !isTurning) model.lock()
        }
    }
    when (val now = screen) {
        is Screen.Open -> Controls(now, job, model)
        is Screen.Locked -> Locked(now.problem, null, isWaiting, model::unlock)
        is Screen.Working -> Locked(null, now, isWaiting) { }
    }
}

@Composable
private fun Locked(problem: Problem?, working: Screen.Working?, isWaiting: Boolean, unlock: () -> Unit) {
    Stage(
        above = {
            Text(
                stringResource(if (isWaiting) R.string.remote_waiting else R.string.remote_title),
                Modifier.padding(top = 12.dp).popIn().semantics { heading() },
                style = MaterialTheme.typography.headlineLarge
            )
        },
        below = {
            Column(Modifier.popIn(2), Arrangement.spacedBy(14.dp)) {
                Text(
                    stringResource(
                        when {
                            working?.isAsking == true -> R.string.remote_asking
                            problem != null -> problem.words()
                            isWaiting -> R.string.remote_waiting_text
                            else -> R.string.remote_text
                        }
                    ),
                    Modifier.semantics { liveRegion = LiveRegionMode.Polite },
                    style = MaterialTheme.typography.bodyLarge
                )
                val context = LocalContext.current
                if (problem == Problem.NO_SCREEN_LOCK) {
                    BigButton(stringResource(R.string.remote_set_lock)) {
                        context.startActivity(Intent(Settings.ACTION_SECURITY_SETTINGS))
                    }
                } else {
                    BigButton(stringResource(R.string.remote_unlock), unlock)
                    // Has a lock of its own, so it does not need this one.
                    QuietButton(stringResource(R.string.control_open)) {
                        context.startActivity(Intent(context, ControlActivity::class.java))
                    }
                    VisitsButton()
                }
            }
        }
    ) {
        Box(Modifier.popIn(1)) {
            WaveButton(stringResource(R.string.remote_unlock), 220.dp, unlock) {
                val ink = MaterialTheme.berry.onColor
                if (working != null) {
                    CircularProgressIndicator(Modifier.size(72.dp), ink, 6.dp)
                } else {
                    Icon(painterResource(R.drawable.ic_finger), null, Modifier.size(116.dp), ink)
                }
            }
        }
    }
}

private fun Problem.words() = when (this) {
    Problem.NO_SCREEN_LOCK -> R.string.remote_no_lock
    Problem.REFUSED -> R.string.remote_refused
    Problem.AWAY -> R.string.text_away
    Problem.OLD_MAC -> R.string.line_old
    Problem.NOT_UNLOCKED -> R.string.remote_not_unlocked
}

@Composable
private fun Controls(open: Screen.Open, job: Job?, model: RemoteModel) {
    val feel = LocalHapticFeedback.current
    fun press(action: RemoteAction, value: Int? = null) {
        feel.performHapticFeedback(HapticFeedbackType.Confirm)
        model.press(action, value)
    }
    Stage(
        above = {
            Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                Row(
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Back(model::lock)
                    Time(open.left, model::lock)
                }
                if (job == null) {
                    Text(
                        stringResource(R.string.remote_open),
                        Modifier.popIn().semantics { heading() },
                        style = MaterialTheme.typography.headlineLarge
                    )
                } else {
                    Box(Modifier.popIn()) {
                        JobCard(job) {
                            feel.performHapticFeedback(HapticFeedbackType.Confirm)
                            model.decide(job, it)
                        }
                    }
                }
            }
        },
        below = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                val context = LocalContext.current
                Box(Modifier.popIn(2)) {
                    BigButton(stringResource(R.string.control_open)) {
                        context.startActivity(Intent(context, ControlActivity::class.java))
                    }
                }
                VisitsButton(Modifier.popIn(2))
                val mayWatch = open.watch != RemoteState.Watch.NOT_ALLOWED
                SwitchRow(
                    R.drawable.ic_watch,
                    stringResource(R.string.watch_mac),
                    stringResource(if (mayWatch) R.string.watch_text else R.string.watch_not_allowed),
                    open.watch == RemoteState.Watch.ON,
                    mayWatch
                ) { press(if (it) RemoteAction.WATCH else RemoteAction.UNWATCH) }
                SwitchRow(R.drawable.ic_awake, stringResource(R.string.remote_awake), null, open.isAwake) {
                    press(if (it) RemoteAction.AWAKE else RemoteAction.SLEEP)
                }
                Panel(Modifier.popIn(3).fillMaxWidth()) {
                    Row(
                        Modifier.heightIn(min = 72.dp).padding(horizontal = 18.dp),
                        Arrangement.spacedBy(14.dp),
                        Alignment.CenterVertically
                    ) {
                        Icon(painterResource(R.drawable.ic_volume), null, Modifier.size(28.dp))
                        val volume = open.volume
                        if (volume == null) {
                            Text(stringResource(R.string.remote_no_volume), style = MaterialTheme.typography.bodyMedium)
                        } else {
                            Volume(volume) { press(RemoteAction.VOLUME, it) }
                        }
                    }
                }
            }
        }
    ) {
        Column(Modifier.popIn(1), horizontalAlignment = Alignment.CenterHorizontally) {
            // Makes room for what the agent is doing.
            val side by animateDpAsState(if (job == null) 200.dp else 112.dp, label = "side")
            WaveButton(stringResource(R.string.remote_lock_mac), side, { press(RemoteAction.LOCK) }) {
                Icon(
                    painterResource(R.drawable.ic_lock),
                    null,
                    Modifier.size(side * 0.44f),
                    MaterialTheme.berry.onColor
                )
            }
            Text(stringResource(R.string.remote_lock_mac), Modifier.padding(top = 10.dp), style = typeOfRow())
        }
    }
}

@Composable
private fun SwitchRow(
    icon: Int,
    name: String,
    text: String?,
    isOn: Boolean,
    isEnabled: Boolean = true,
    turn: (Boolean) -> Unit
) = Panel(Modifier.popIn(2).fillMaxWidth()) {
    Row(
        // All of it can be tapped, and not only the small switch.
        Modifier.toggleable(value = isOn, enabled = isEnabled, role = Role.Switch, onValueChange = turn)
            .heightIn(min = 72.dp).padding(horizontal = 18.dp, vertical = 10.dp),
        Arrangement.spacedBy(14.dp),
        Alignment.CenterVertically
    ) {
        Icon(painterResource(icon), null, Modifier.size(28.dp))
        Column(Modifier.weight(1f)) {
            Text(name, style = typeOfRow())
            if (text != null) Text(text, style = MaterialTheme.typography.bodySmall)
        }
        Switch(
            isOn,
            null,
            enabled = isEnabled,
            colors = SwitchDefaults.colors(
                checkedTrackColor = MaterialTheme.berry.wave,
                checkedThumbColor = MaterialTheme.berry.onColor
            )
        )
    }
}

/** Only there once somebody was at the Mac. */
@Composable
private fun VisitsButton(modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val visits by context.bringback.alerts.all.collectAsStateWithLifecycle()
    if (visits.isEmpty()) return
    Box(modifier) {
        QuietButton(pluralStringResource(R.plurals.alerts_open, visits.size, visits.size)) {
            context.startActivity(Intent(context, AlertsActivity::class.java))
        }
    }
}

@Composable
private fun typeOfRow() = MaterialTheme.typography.titleMedium

/** To the page where one chooses between these and seeing the Mac. */
@Composable
private fun Back(lock: () -> Unit) {
    Panel(Modifier, CircleShape, lock) {
        Row(
            Modifier.heightIn(min = 48.dp).padding(horizontal = 16.dp),
            Arrangement.spacedBy(8.dp),
            Alignment.CenterVertically
        ) {
            Icon(painterResource(R.drawable.ic_back), null, Modifier.size(20.dp))
            Text(stringResource(R.string.back), style = MaterialTheme.typography.labelLarge)
        }
    }
}

/** How long it stays open. A tap locks it at once. */
@Composable
private fun Time(left: Int, lock: () -> Unit) {
    val name = stringResource(R.string.remote_lock)
    Panel(Modifier.semantics { contentDescription = name }, CircleShape, lock) {
        Row(
            Modifier.heightIn(min = 48.dp).padding(horizontal = 16.dp),
            Arrangement.spacedBy(8.dp),
            Alignment.CenterVertically
        ) {
            Icon(painterResource(R.drawable.ic_lock), null, Modifier.size(20.dp))
            Text(
                stringResource(R.string.remote_time, left / 60, left % 60),
                style = MaterialTheme.typography.labelLarge
            )
        }
    }
}

@Composable
private fun Volume(volume: Int, set: (Int) -> Unit) {
    // Follows the finger, and the Mac hears of it when the finger lets go.
    var at by remember(volume) { mutableFloatStateOf(volume.toFloat()) }
    val name = stringResource(R.string.remote_volume)
    Slider(
        at,
        { at = it },
        Modifier.semantics { contentDescription = name },
        onValueChangeFinished = { set(at.roundToInt()) },
        valueRange = 0f..100f,
        colors = SliderDefaults.colors(
            thumbColor = MaterialTheme.berry.wave,
            activeTrackColor = MaterialTheme.berry.wave
        )
    )
}
