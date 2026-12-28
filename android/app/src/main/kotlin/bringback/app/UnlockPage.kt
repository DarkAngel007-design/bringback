package bringback.app

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp

/** The Mac shows its lock screen. [unlock] gets a typed password, or null for the saved one. */
@Composable
fun UnlockPage(state: ControlActivity.State.MacLocked, unlock: (String?) -> Unit, privacy: Privacy, close: () -> Unit) {
    var wantsAnother by remember { mutableStateOf(false) }
    // On purpose only in memory, and gone when the page is.
    var password by remember { mutableStateOf("") }
    val usesSaved = state.isSaved && !wantsAnother
    LaunchedEffect(state) { if (state.problem != null) password = "" }
    Column(
        Modifier.fillMaxSize().imePadding().verticalScroll(rememberScrollState()).padding(32.dp),
        Arrangement.spacedBy(18.dp, Alignment.CenterVertically),
        Alignment.CenterHorizontally
    ) {
        if (state.isBusy) {
            CircularProgressIndicator(Modifier.size(56.dp), MaterialTheme.berry.wave, 5.dp)
        } else {
            Icon(painterResource(R.drawable.ic_lock), null, Modifier.size(56.dp), MaterialTheme.berry.wave)
        }
        Text(
            stringResource(if (state.isBusy) R.string.unlock_busy else R.string.unlock_title),
            Modifier.semantics { heading() },
            color = Color.White,
            textAlign = TextAlign.Center,
            style = MaterialTheme.typography.headlineMedium
        )
        if (state.isBusy) return@Column
        val text = state.problem ?: if (usesSaved) R.string.unlock_saved else R.string.unlock_text
        Text(
            stringResource(text),
            Modifier.widthIn(max = 420.dp).semantics { liveRegion = LiveRegionMode.Polite },
            color = Color.White.copy(alpha = 0.8f),
            textAlign = TextAlign.Center,
            style = MaterialTheme.typography.bodyLarge
        )
        val send = {
            if (usesSaved) {
                unlock(null)
            } else if (password.isNotEmpty()) {
                unlock(password)
            }
        }
        Column(Modifier.widthIn(max = 420.dp), Arrangement.spacedBy(12.dp)) {
            if (!usesSaved) PasswordField(password, { password = it }, send)
            BigButton(stringResource(R.string.unlock_mac), send)
            if (usesSaved) QuietButton(stringResource(R.string.unlock_another)) { wantsAnother = true }
            val black = if (privacy.isOn) R.string.private_is_on else R.string.private_is_off
            QuietButton(stringResource(black)) { privacy.choose(!privacy.isOn) }
            QuietButton(stringResource(R.string.back), close)
        }
    }
}

@Composable
private fun PasswordField(password: String, change: (String) -> Unit, send: () -> Unit) {
    val name = stringResource(R.string.unlock_password)
    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { focus.requestFocus() }
    BasicTextField(
        password,
        change,
        Modifier.fillMaxWidth()
            .focusRequester(focus)
            .background(KEY, MaterialTheme.shapes.medium)
            .padding(18.dp)
            .semantics { contentDescription = name },
        textStyle = MaterialTheme.typography.bodyLarge.copy(color = Color.White),
        cursorBrush = SolidColor(MaterialTheme.berry.wave),
        singleLine = true,
        visualTransformation = PasswordVisualTransformation(),
        keyboardOptions = KeyboardOptions(
            autoCorrectEnabled = false,
            keyboardType = KeyboardType.Password,
            imeAction = ImeAction.Go
        ),
        keyboardActions = KeyboardActions { send() },
        decorationBox = { field ->
            if (password.isEmpty()) {
                Text(name, color = Color.White.copy(alpha = 0.6f), style = MaterialTheme.typography.bodyLarge)
            }
            field()
        }
    )
}

/** Asked when the person closes the page after it has unlocked the Mac. [leave] gets whether it stays unlocked. */
@Composable
fun LeaveQuestion(stay: () -> Unit, leave: (Boolean) -> Unit) {
    AlertDialog(
        stay,
        confirmButton = { BigButton(stringResource(R.string.remote_lock_mac)) { leave(false) } },
        dismissButton = { QuietButton(stringResource(R.string.leave_unlocked)) { leave(true) } },
        title = { Text(stringResource(R.string.leave_title)) },
        text = { Text(stringResource(R.string.leave_text)) }
    )
}
