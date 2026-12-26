package bringback.app

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import bringback.app.PairingModel.Problem
import bringback.app.PairingModel.Screen

/** Everything a person can do on these screens. */
class PairingActions(
    val scan: () -> Unit,
    val scanned: (String) -> Unit,
    val back: () -> Unit,
    val unpair: () -> Unit,
    val openSettings: () -> Unit,
    val pickFiles: () -> Unit
)

@Composable
fun PairingScreen(screen: Screen, files: List<Sending>, isCameraAllowed: Boolean, actions: PairingActions) {
    Surface(Modifier.fillMaxSize()) {
        when (screen) {
            Screen.Loading -> Unit
            Screen.Welcome -> Welcome(actions)
            is Screen.Scan -> if (isCameraAllowed) Scanner(screen.sawOtherCode, actions) else CameraOff(actions)
            Screen.Connecting -> Connecting(actions)
            is Screen.Compare -> Compare(screen.code, actions)
            Screen.Paired -> Paired(files, actions)
            is Screen.Failed -> Failed(screen.problem, actions)
        }
    }
}

/** A title and text in the middle, and buttons at the bottom where a thumb reaches them. */
@Composable
private fun Page(title: String, buttons: @Composable () -> Unit, content: @Composable () -> Unit) {
    Column(
        Modifier.fillMaxSize().safeDrawingPadding().padding(24.dp),
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        Column(
            Modifier.weight(1f).widthIn(max = 480.dp).verticalScroll(rememberScrollState()),
            verticalArrangement = Arrangement.spacedBy(16.dp, Alignment.CenterVertically),
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            Text(
                title,
                Modifier.semantics { heading() },
                style = MaterialTheme.typography.headlineMedium,
                textAlign = TextAlign.Center
            )
            content()
        }
        Column(
            Modifier.widthIn(max = 480.dp).fillMaxWidth().padding(top = 16.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)
        ) { buttons() }
    }
}

@Composable
private fun Body(text: String) {
    Text(
        text,
        style = MaterialTheme.typography.bodyLarge,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        textAlign = TextAlign.Center
    )
}

@Composable
private fun Welcome(actions: PairingActions) {
    val steps = listOf(
        stringResource(R.string.welcome_step_1, stringResource(R.string.app_name)),
        stringResource(R.string.welcome_step_2),
        stringResource(R.string.welcome_step_3)
    )
    Page(
        stringResource(R.string.welcome_title),
        buttons = { Button(actions.scan, Modifier.fillMaxWidth()) { Text(stringResource(R.string.scan)) } }
    ) {
        Body(stringResource(R.string.welcome_text))
        Spacer(Modifier.height(8.dp))
        steps.forEachIndexed { index, step -> Step(index + 1, step) }
    }
}

@Composable
private fun Step(number: Int, text: String) {
    Row(
        Modifier.fillMaxWidth().semantics(mergeDescendants = true) {},
        horizontalArrangement = Arrangement.spacedBy(16.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Box(
            Modifier.size(32.dp).background(MaterialTheme.colorScheme.secondaryContainer, CircleShape),
            contentAlignment = Alignment.Center
        ) { Text("$number", color = MaterialTheme.colorScheme.onSecondaryContainer, fontWeight = FontWeight.Medium) }
        Text(text, style = MaterialTheme.typography.bodyLarge)
    }
}

@Composable
private fun Scanner(sawOtherCode: Boolean, actions: PairingActions) {
    Box(Modifier.fillMaxSize().background(Color.Black)) {
        CodeScanner(actions.scanned, Modifier.fillMaxSize())
        Column(
            Modifier.fillMaxSize().safeDrawingPadding().padding(24.dp),
            verticalArrangement = Arrangement.SpaceBetween,
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            val hint = if (sawOtherCode) {
                stringResource(R.string.scan_other, stringResource(R.string.app_name))
            } else {
                stringResource(R.string.scan_hint)
            }
            Text(
                hint,
                Modifier
                    .semantics { liveRegion = LiveRegionMode.Polite }
                    .background(Color.Black.copy(alpha = 0.65f), RoundedCornerShape(16.dp))
                    .padding(horizontal = 16.dp, vertical = 12.dp),
                color = Color.White,
                textAlign = TextAlign.Center
            )
            FilledTonalButton(actions.back) { Text(stringResource(R.string.cancel)) }
        }
    }
}

@Composable
private fun CameraOff(actions: PairingActions) {
    Page(
        stringResource(R.string.camera_title, stringResource(R.string.app_name)),
        buttons = {
            Button(actions.openSettings, Modifier.fillMaxWidth()) { Text(stringResource(R.string.open_settings)) }
            TextButton(actions.back, Modifier.fillMaxWidth()) { Text(stringResource(R.string.cancel)) }
        }
    ) { Body(stringResource(R.string.camera_text)) }
}

@Composable
private fun Connecting(actions: PairingActions) {
    Page(
        stringResource(R.string.connecting),
        buttons = { CancelButton(actions) }
    ) { CircularProgressIndicator() }
}

@Composable
private fun Compare(code: String, actions: PairingActions) {
    Page(
        stringResource(R.string.compare_title),
        buttons = { CancelButton(actions) }
    ) {
        Text(
            "${code.take(3)} ${code.drop(3)}",
            // Read out digit by digit, and not as one large number.
            Modifier.semantics { contentDescription = code.toList().joinToString(" ") },
            fontSize = 56.sp,
            fontWeight = FontWeight.SemiBold,
            style = MaterialTheme.typography.displayLarge.copy(fontFeatureSettings = "tnum"),
            maxLines = 1
        )
        Body(stringResource(R.string.compare_yes))
        Body(stringResource(R.string.compare_no))
        Row(
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
            Text(stringResource(R.string.compare_waiting), style = MaterialTheme.typography.bodyMedium)
        }
    }
}

@Composable
private fun CancelButton(actions: PairingActions) {
    OutlinedButton(actions.back, Modifier.fillMaxWidth()) { Text(stringResource(R.string.cancel)) }
}

@Composable
private fun Paired(files: List<Sending>, actions: PairingActions) {
    var isAsking by remember { mutableStateOf(false) }
    Page(
        if (files.isEmpty()) stringResource(R.string.paired_title) else sendingTitle(files),
        buttons = {
            Button(actions.pickFiles, Modifier.fillMaxWidth()) { Text(stringResource(R.string.send_files)) }
            TextButton({ isAsking = true }, Modifier.fillMaxWidth()) { Text(stringResource(R.string.unpair)) }
        }
    ) {
        if (files.isEmpty()) {
            Body(stringResource(R.string.paired_text, stringResource(R.string.app_name)))
        } else {
            // The page scrolls too, so the list needs an end of its own.
            SendingList(files, Modifier.heightIn(max = 480.dp))
        }
    }
    if (isAsking) {
        AlertDialog(
            onDismissRequest = { isAsking = false },
            title = { Text(stringResource(R.string.unpair_title)) },
            text = { Text(stringResource(R.string.unpair_text)) },
            confirmButton = { TextButton(actions.unpair) { Text(stringResource(R.string.unpair)) } },
            dismissButton = { TextButton({ isAsking = false }) { Text(stringResource(R.string.cancel)) } }
        )
    }
}

@Composable
private fun Failed(problem: Problem, actions: PairingActions) {
    val app = stringResource(R.string.app_name)
    val (title, text) = when (problem) {
        Problem.Unreachable -> stringResource(R.string.unreachable_title) to stringResource(R.string.unreachable_text)
        Problem.LocalNetwork ->
            stringResource(R.string.local_network_title, app) to stringResource(R.string.local_network_text, app)
        Problem.WrongMac -> stringResource(R.string.wrong_mac_title) to stringResource(R.string.wrong_mac_text)
        Problem.Interrupted -> stringResource(R.string.interrupted_title) to stringResource(R.string.interrupted_text)
        Problem.OtherVersion ->
            stringResource(R.string.other_version_title) to stringResource(R.string.other_version_text, app)
        Problem.NotSaved -> stringResource(R.string.not_saved_title) to stringResource(R.string.not_saved_text)
        is Problem.Refused -> problem.message to problem.nextStep
    }
    Page(
        title,
        buttons = {
            if (problem == Problem.LocalNetwork) {
                Button(actions.openSettings, Modifier.fillMaxWidth()) { Text(stringResource(R.string.open_settings)) }
                OutlinedButton(actions.scan, Modifier.fillMaxWidth()) { Text(stringResource(R.string.try_again)) }
            } else {
                Button(actions.scan, Modifier.fillMaxWidth()) { Text(stringResource(R.string.try_again)) }
            }
            TextButton(actions.back, Modifier.fillMaxWidth()) { Text(stringResource(R.string.cancel)) }
        }
    ) { Body(text) }
}
