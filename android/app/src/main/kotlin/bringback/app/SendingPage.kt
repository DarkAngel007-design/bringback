package bringback.app

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp

val List<Sending>.isAllSent: Boolean get() = isNotEmpty() && all { it.state is Sending.State.Done }

/** The whole screen for what is on its way: the picture in the light, and the rest on a panel. */
@Composable
fun SendingPage(files: List<Sending>, hide: () -> Unit, cancel: () -> Unit) {
    BackHandler(onBack = hide)
    val feel = LocalHapticFeedback.current
    val isAllSent = files.isAllSent
    LaunchedEffect(isAllSent) { if (isAllSent) feel.performHapticFeedback(HapticFeedbackType.Confirm) }
    BoxWithConstraints(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background)) {
        if (maxWidth > maxHeight && maxWidth >= 560.dp) {
            Glow(across = 0.24f)
            Row(Modifier.fillMaxSize().safeDrawingPadding().padding(16.dp), Arrangement.spacedBy(16.dp)) {
                Box(Modifier.weight(1f).fillMaxHeight(), Alignment.Center) {
                    WavePicture(files, 220.dp)
                    if (isAllSent) Confetti(Modifier.size(220.dp))
                }
                Panel(Modifier.weight(1f).align(Alignment.CenterVertically), MaterialTheme.shapes.extraLarge) {
                    Column(Modifier.verticalScroll(rememberScrollState()).padding(24.dp)) {
                        Details(files, hide, cancel)
                    }
                }
            }
        } else {
            Glow(down = 0.32f)
            Column(Modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally) {
                Box(Modifier.weight(1f).fillMaxWidth().statusBarsPadding(), Alignment.Center) {
                    WavePicture(files, 264.dp, Modifier.padding(16.dp))
                    if (isAllSent) Confetti(Modifier.size(264.dp))
                }
                Panel(Modifier.fillMaxWidth(), RoundedCornerShape(topStart = 40.dp, topEnd = 40.dp)) {
                    Box(contentAlignment = Alignment.TopCenter) {
                        Column(Modifier.widthIn(max = 560.dp).navigationBarsPadding().padding(24.dp)) {
                            Details(files, hide, cancel)
                        }
                    }
                }
            }
        }
    }
}

/** What is going on, the files, and the way out. */
@Composable
fun Details(files: List<Sending>, close: () -> Unit, cancel: () -> Unit) {
    val failed = files.filter { it.state is Sending.State.Failed }
    Column(verticalArrangement = Arrangement.spacedBy(18.dp)) {
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(
                sendingTitle(files),
                Modifier.semantics {
                    heading()
                    liveRegion = LiveRegionMode.Polite
                },
                style = MaterialTheme.typography.headlineMedium
            )
            // The row below says it all for a single file that was not sent.
            if (files.size > 1 || failed.isEmpty()) {
                Text(
                    subtitle(files),
                    style = MaterialTheme.typography.bodyLarge,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.MiddleEllipsis
                )
            }
        }
        if (files.size > 1) {
            LazyRow(
                horizontalArrangement = Arrangement.spacedBy(12.dp),
                // Room for the marks at the corners.
                contentPadding = PaddingValues(end = 8.dp, bottom = 6.dp)
            ) { items(files, key = { it.id }, contentType = { "file" }) { Thumbnail(it, 84.dp) } }
        }
        if (failed.isNotEmpty()) {
            LazyColumn(Modifier.heightIn(max = 240.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                items(failed, key = { it.id }, contentType = { "file" }) { SendingRow(it) }
            }
        }
        if (files.isAllSent) {
            Text(
                if (files.any { it.isOnlySaved }) {
                    stringResource(R.string.only_saved_text, stringResource(R.string.app_name))
                } else {
                    stringResource(R.string.where_text)
                },
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            val isOver = files.all { it.isOver }
            BigButton(stringResource(if (isOver) R.string.done else R.string.hide), close)
            if (!isOver) QuietButton(stringResource(R.string.cancel_sending), cancel)
        }
    }
}

/** One file: its name while it waits, and how much has gone. Several: how many of them are there. */
@Composable
private fun subtitle(files: List<Sending>): String {
    val single = files.singleOrNull()
    if (single != null) {
        val state = single.state
        return if (state is Sending.State.Moving || state is Sending.State.Looking) describe(state) else single.name
    }
    val done = files.count { it.state is Sending.State.Done }
    // Before the first one moves, say what is going on.
    val now = files.firstOrNull { !it.isOver }?.state
    if (done == 0 && now != null && now !is Sending.State.Moving) return describe(now)
    return pluralStringResource(R.plurals.sent_of, files.size, done, files.size)
}
