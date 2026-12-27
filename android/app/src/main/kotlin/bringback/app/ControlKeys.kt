package bringback.app

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import bringback.link.ControlInput
import bringback.link.ControlInput.Click
import bringback.link.ControlInput.Gesture
import bringback.link.ControlInput.Held
import bringback.link.ControlInput.Key
import bringback.link.ControlInput.KeyPress
import bringback.link.ControlInput.RightClick
import bringback.link.ControlInput.Text
import bringback.link.ControlInput.What
import bringback.link.ControlInput.With

/** What people do all the time, with one tap each. */
private class Action(val name: Int, vararg val inputs: ControlInput)

private fun command(letter: String, vararg more: Held) = With(setOf(Held.COMMAND) + more, Text(letter))

/** The ones used most come first, because the others have to be scrolled to. */
private val actions = listOf(
    Action(R.string.act_right_click, RightClick),
    Action(R.string.act_double_click, Click, Click),
    Action(R.string.act_copy, command("c")),
    Action(R.string.act_paste, command("v")),
    Action(R.string.act_undo, command("z")),
    Action(R.string.act_search, With(setOf(Held.COMMAND), KeyPress(Key.SPACE))),
    Action(R.string.act_last_app, With(setOf(Held.COMMAND), KeyPress(Key.TAB))),
    Action(R.string.act_all_windows, Gesture(What.MISSION_CONTROL)),
    Action(R.string.act_play, KeyPress(Key.PLAY_PAUSE)),
    Action(R.string.act_close_window, command("w")),
    Action(R.string.act_full_screen, command("f", Held.CONTROL)),
    Action(R.string.act_select_all, command("a")),
    Action(R.string.act_save, command("s")),
    Action(R.string.act_find, command("f")),
    Action(R.string.act_screenshot, command("3", Held.SHIFT)),
    Action(R.string.act_desktop, Gesture(What.SHOW_DESKTOP))
)

/** A key that a thumb cannot miss. */
@Composable
fun Cap(text: String, modifier: Modifier = Modifier, isOn: Boolean = false, name: String = text, onClick: () -> Unit) {
    val berry = MaterialTheme.berry
    val feel = LocalHapticFeedback.current
    val shape = RoundedCornerShape(14.dp)
    Box(
        modifier.heightIn(min = 48.dp).widthIn(min = 48.dp).clip(shape)
            .background(if (isOn) berry.wave else KEY)
            .clickable(role = Role.Button) {
                feel.performHapticFeedback(HapticFeedbackType.VirtualKey)
                onClick()
            }
            .semantics { contentDescription = name }
            .padding(horizontal = 12.dp),
        Alignment.Center
    ) {
        Text(
            text,
            color = if (isOn) berry.onColor else Color.White,
            style = MaterialTheme.typography.labelLarge,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis
        )
    }
}

/** In one row that scrolls, or in as many as they need if there is room. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun Actions(held: HeldKeys, isWide: Boolean, say: (ControlInput) -> Unit) {
    val content: @Composable () -> Unit = {
        // So that nobody wonders why the next letter does something else.
        for (key in held.now) HeldCap(key, held)
        for (action in actions) Cap(stringResource(action.name)) { action.inputs.forEach(say) }
    }
    if (isWide) {
        FlowRow(
            Modifier.fillMaxWidth(),
            Arrangement.spacedBy(8.dp),
            Arrangement.spacedBy(8.dp)
        ) { content() }
    } else {
        Row(
            Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = 12.dp),
            Arrangement.spacedBy(8.dp)
        ) { content() }
    }
}

@Composable
private fun HeldCap(key: Held, held: HeldKeys, modifier: Modifier = Modifier) {
    val hold = held.of(key)
    val state = stringResource(
        when (hold) {
            HeldKeys.Hold.OFF -> R.string.held_off
            HeldKeys.Hold.ONCE -> R.string.held_once
            HeldKeys.Hold.LOCKED -> R.string.held_locked
        }
    )
    val edge = if (hold == HeldKeys.Hold.LOCKED) Color.White else Color.Transparent
    Cap(
        key.sign(),
        modifier.semantics { stateDescription = state }.border(2.dp, edge, RoundedCornerShape(14.dp)),
        hold != HeldKeys.Hold.OFF,
        stringResource(key.title())
    ) { held.tap(key) }
}

/** Words, as on the keys of a Mac. The signs alone are tiny, and few people know all of them. */
private fun Held.sign() = when (this) {
    Held.CONTROL -> "ctrl"
    Held.OPTION -> "opt"
    Held.SHIFT -> "shift"
    Held.COMMAND -> "⌘ cmd"
}

private fun Held.title() = when (this) {
    Held.CONTROL -> R.string.key_control
    Held.OPTION -> R.string.key_option
    Held.SHIFT -> R.string.key_shift
    Held.COMMAND -> R.string.key_command
}

/** ⌘ ⌥ ⌃ ⇧ in one row. */
@Composable
fun HeldRow(held: HeldKeys) {
    Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(8.dp)) {
        for (key in Held.entries) HeldCap(key, held, Modifier.weight(1f))
    }
}

/** Everything that a Mac's keyboard has around the letters. */
@Composable
fun MacKeys(held: HeldKeys, say: (ControlInput) -> Unit) {
    Column(Modifier.fillMaxWidth(), Arrangement.spacedBy(8.dp)) {
        HeldRow(held)
        for (row in rows) {
            Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(8.dp)) {
                for ((key, label) in row) Cap(label, Modifier.weight(1f)) { say(KeyPress(key)) }
            }
        }
    }
}

private val rows = listOf(
    listOf(Key.ESCAPE to "esc", Key.TAB to "tab", Key.DELETE to "delete", Key.RETURN to "return"),
    listOf(Key.LEFT to "←", Key.DOWN to "↓", Key.UP to "↑", Key.RIGHT to "→"),
    listOf(Key.HOME to "home", Key.PAGE_UP to "pg up", Key.PAGE_DOWN to "pg dn", Key.END to "end"),
    listOf(Key.F1 to "F1", Key.F2 to "F2", Key.F3 to "F3", Key.F4 to "F4"),
    listOf(Key.F5 to "F5", Key.F6 to "F6", Key.F7 to "F7", Key.F8 to "F8"),
    listOf(Key.F9 to "F9", Key.F10 to "F10", Key.F11 to "F11", Key.F12 to "F12")
)

/** Lies on black, whether the phone is dark or light. */
val KEY = Color(0xFF26242E)
