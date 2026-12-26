package bringback.app

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp

/** The files at a glance: what they are, how far all of them are, and a clear end. */
@Composable
fun SendingSummary(files: List<Sending>, isAllSent: Boolean) {
    val failed = files.filter { it.state is Sending.State.Failed }
    Column(verticalArrangement = Arrangement.spacedBy(20.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(16.dp), verticalAlignment = Alignment.CenterVertically) {
            files.singleOrNull()?.let { Thumbnail(it, 72.dp) }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(
                    sendingTitle(files),
                    Modifier.semantics {
                        heading()
                        liveRegion = LiveRegionMode.Polite
                    },
                    style = MaterialTheme.typography.headlineSmall,
                    fontWeight = FontWeight.SemiBold
                )
                Text(
                    subtitle(files),
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.MiddleEllipsis
                )
            }
            AnimatedContent(isAllSent, label = "finish") { if (it) BigCheck() }
        }
        if (files.size > 1) {
            LazyRow(
                horizontalArrangement = Arrangement.spacedBy(14.dp),
                // Room for the marks at the corners.
                contentPadding = PaddingValues(end = 8.dp, bottom = 6.dp)
            ) { items(files, key = { it.id }) { Thumbnail(it, 64.dp) } }
        }
        if (failed.isEmpty()) {
            Together(files, isAllSent)
        } else {
            LazyColumn(Modifier.heightIn(max = 280.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                items(failed, key = { it.id }) { SendingRow(it) }
            }
        }
    }
}

/** One bar for all files. It moves by itself while there is nothing to measure yet. */
@Composable
private fun Together(files: List<Sending>, isAllSent: Boolean) {
    val shape = Modifier.fillMaxWidth().height(8.dp).clip(CircleShape)
    val sent = files.progress()
    if (!isAllSent && sent == 0f) {
        LinearProgressIndicator(shape, strokeCap = StrokeCap.Round)
        return
    }
    val progress by animateFloatAsState(if (isAllSent) 1f else sent, label = "progress")
    LinearProgressIndicator(
        progress = { progress },
        modifier = shape,
        color = if (isAllSent) MaterialTheme.colorScheme.tertiary else MaterialTheme.colorScheme.primary,
        strokeCap = StrokeCap.Round,
        drawStopIndicator = {}
    )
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

@Composable
private fun BigCheck() {
    val drawn = remember { Animatable(0f) }
    LaunchedEffect(Unit) { drawn.animateTo(1f, tween(420, delayMillis = 120)) }
    Check(Modifier.size(52.dp)) { drawn.value }
}
