package bringback.app

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import bringback.app.PairingModel.Problem
import bringback.app.PairingModel.Screen

/** What went to the Mac, and what came from it. */
class Transfers(val sent: List<Sending>, val arrived: List<Arrived>)

/** Everything a person can do on these screens. */
class PairingActions(
    val scan: () -> Unit,
    val scanned: (String) -> Unit,
    val back: () -> Unit,
    val unpair: () -> Unit,
    /** The person has seen that the two are paired. */
    val joined: () -> Unit,
    val open: (Arrived) -> Unit,
    val openSettings: () -> Unit,
    val pickFiles: () -> Unit,
    val pickPhotos: () -> Unit,
    val sendCopied: () -> Unit
)

@Composable
fun PairingScreen(screen: Screen, transfers: Transfers, isCameraAllowed: Boolean, actions: PairingActions) {
    // The moment after the digits were compared is a small celebration, and only then.
    var hasCompared by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(screen) {
        if (screen is Screen.Compare) {
            hasCompared = true
        } else if (screen != Screen.Paired) {
            hasCompared = false
        }
    }
    Surface(Modifier.fillMaxSize()) {
        Swap(screen, "pairing") { shown ->
            when (shown) {
                Screen.Loading -> Unit
                Screen.Welcome -> Welcome(R.string.welcome_title, actions)
                Screen.Left -> Welcome(R.string.left_title, actions)
                is Screen.Scan -> if (isCameraAllowed) Scanner(shown.sawOtherCode, actions) else CameraOff(actions)
                Screen.Connecting -> Connecting(actions)
                is Screen.Compare -> Compare(shown.code, actions)
                Screen.Paired -> if (hasCompared) {
                    JustPaired {
                        hasCompared = false
                        actions.joined()
                    }
                } else {
                    Home(transfers, actions)
                }
                is Screen.Failed -> Failed(shown.problem, actions)
            }
        }
    }
}

/** A title at the top, the big shape in the light, and what to do at the bottom, where a thumb reaches it. */
@Composable
private fun Page(
    title: String,
    text: @Composable () -> Unit,
    buttons: @Composable () -> Unit,
    hasFloaters: Boolean = false,
    shape: @Composable BoxScope.() -> Unit
) {
    Stage(
        above = {
            Text(
                title,
                Modifier.padding(top = 12.dp).semantics { heading() },
                style = MaterialTheme.typography.headlineLarge
            )
        },
        below = {
            Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                text()
                Column(Modifier.padding(top = 6.dp), Arrangement.spacedBy(10.dp)) { buttons() }
            }
        },
        hasFloaters = hasFloaters,
        shape = shape
    )
}

@Composable
private fun Body(text: String) = Text(text, style = MaterialTheme.typography.bodyLarge)

@Composable
private fun Welcome(title: Int, actions: PairingActions) {
    val steps = listOf(
        stringResource(R.string.welcome_step_1, stringResource(R.string.app_name)),
        stringResource(R.string.welcome_step_2),
        stringResource(R.string.welcome_step_3)
    )
    Page(
        stringResource(title),
        text = {
            Panel(Modifier.fillMaxWidth()) {
                Column(Modifier.padding(16.dp), Arrangement.spacedBy(12.dp)) {
                    steps.forEachIndexed { index, step -> Step(index + 1, step) }
                }
            }
            Text(
                stringResource(R.string.welcome_text),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        },
        buttons = { BigButton(stringResource(R.string.scan), actions.scan) },
        hasFloaters = true
    ) {
        WaveButton(stringResource(R.string.scan), 196.dp, actions.scan) {
            Icon(painterResource(R.drawable.ic_scan), null, Modifier.size(92.dp), tint = MaterialTheme.berry.onColor)
        }
    }
}

@Composable
private fun Step(number: Int, text: String) {
    val berry = MaterialTheme.berry
    Row(
        Modifier.fillMaxWidth().semantics(mergeDescendants = true) {},
        Arrangement.spacedBy(14.dp),
        Alignment.CenterVertically
    ) {
        val color = listOf(berry.photos, berry.files, berry.copied)[(number - 1) % 3]
        Box(Modifier.size(36.dp).background(color, SmallWaves), Alignment.Center) {
            Text("$number", color = berry.onColor, style = MaterialTheme.typography.titleMedium)
        }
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
                    .background(Color.Black.copy(alpha = 0.65f), MaterialTheme.shapes.medium)
                    .padding(horizontal = 16.dp, vertical = 12.dp),
                color = Color.White,
                textAlign = TextAlign.Center
            )
            Box(Modifier.widthIn(max = 480.dp)) { BigButton(stringResource(R.string.cancel), actions.back) }
        }
    }
}

@Composable
private fun CameraOff(actions: PairingActions) {
    Page(
        stringResource(R.string.camera_title, stringResource(R.string.app_name)),
        text = { Body(stringResource(R.string.camera_text)) },
        buttons = {
            BigButton(stringResource(R.string.open_settings), actions.openSettings)
            CancelButton(actions)
        }
    ) { BigTrouble() }
}

@Composable
private fun Connecting(actions: PairingActions) {
    Page(
        stringResource(R.string.connecting),
        text = {},
        buttons = { CancelButton(actions) }
    ) { Searching(Modifier.size(220.dp)) }
}

@Composable
private fun Compare(code: String, actions: PairingActions) {
    Page(
        stringResource(R.string.compare_title),
        text = {
            Body(stringResource(R.string.compare_yes))
            Body(stringResource(R.string.compare_no))
        },
        buttons = { CancelButton(actions) }
    ) {
        Text(
            "${code.take(3)}\n${code.drop(3)}",
            // Read out digit by digit, and not as one large number.
            Modifier.semantics { contentDescription = code.toList().joinToString(" ") },
            style = MaterialTheme.typography.displayLarge,
            // The digits keep their size when the person has chosen large letters. They are large already.
            fontSize = with(LocalDensity.current) { 84.dp.toSp() },
            lineHeight = with(LocalDensity.current) { 86.dp.toSp() }
        )
    }
}

@Composable
private fun CancelButton(actions: PairingActions) = QuietButton(stringResource(R.string.cancel), actions.back)

@Composable
private fun BigTrouble() = Trouble(Modifier.size(180.dp))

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
        text = { Body(text) },
        buttons = {
            if (problem == Problem.LocalNetwork) {
                BigButton(stringResource(R.string.open_settings), actions.openSettings)
                QuietButton(stringResource(R.string.try_again), actions.scan)
            } else {
                BigButton(stringResource(R.string.try_again), actions.scan)
            }
            CancelButton(actions)
        }
    ) { BigTrouble() }
}
