package bringback.app

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp

/** The screen of a paired phone: pick something to send, or see how it is going. */
@Composable
fun Home(files: List<Sending>, actions: PairingActions) {
    val app = LocalContext.current.bringback
    Watching()
    if (files.isNews(app.seen)) {
        SendingPage(files) { app.seen = files.looks() }
        return
    }
    Stage(
        above = {
            Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                TopRow(actions.unpair)
                Text(
                    stringResource(R.string.home_title),
                    Modifier.semantics { heading() },
                    style = MaterialTheme.typography.headlineLarge
                )
            }
        },
        below = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Ways(actions)
                if (files.isEmpty()) ShareHint() else Last(files) { app.seen = emptySet() }
            }
        }
    ) { WaveButton(stringResource(R.string.send_something), 240.dp, actions.pickFiles) { ArrowUp(96.dp) } }
}

@Composable
private fun TopRow(unpair: () -> Unit) {
    var isOpen by remember { mutableStateOf(false) }
    var isAsking by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween, Alignment.CenterVertically) {
        Panel(shape = CircleShape) {
            Row(
                Modifier.padding(horizontal = 14.dp, vertical = 8.dp),
                Arrangement.spacedBy(8.dp),
                Alignment.CenterVertically
            ) {
                Canvas(Modifier.size(10.dp)) { drawCircle(Color(0xFF19C964)) }
                Text(stringResource(R.string.paired_title), style = MaterialTheme.typography.labelLarge)
            }
        }
        Box {
            IconButton({ isOpen = true }) { Icon(painterResource(R.drawable.ic_more), stringResource(R.string.more)) }
            DropdownMenu(isOpen, { isOpen = false }) {
                DropdownMenuItem({ Text(stringResource(R.string.unpair)) }, {
                    isOpen = false
                    isAsking = true
                })
            }
        }
    }
    if (isAsking) {
        AlertDialog(
            onDismissRequest = { isAsking = false },
            title = { Text(stringResource(R.string.unpair_title)) },
            text = { Text(stringResource(R.string.unpair_text)) },
            confirmButton = { TextButton(unpair) { Text(stringResource(R.string.unpair)) } },
            dismissButton = { TextButton({ isAsking = false }) { Text(stringResource(R.string.cancel)) } }
        )
    }
}

@Composable
private fun Ways(actions: PairingActions) {
    val berry = MaterialTheme.berry
    // All three as tall as the tallest, also with very large letters.
    Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min), Arrangement.spacedBy(10.dp)) {
        val same = Modifier.weight(1f).fillMaxHeight()
        Tile(stringResource(R.string.photos), R.drawable.ic_photos, berry.photos, same, actions.pickPhotos)
        Tile(stringResource(R.string.files), R.drawable.ic_file, berry.files, same, actions.pickFiles)
        Tile(stringResource(R.string.copied), R.drawable.ic_copied, berry.copied, same, actions.sendCopied)
    }
}

@Composable
private fun ShareHint() {
    Panel(Modifier.fillMaxWidth()) {
        Row(Modifier.padding(16.dp), Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
            Icon(
                painterResource(R.drawable.ic_share),
                null,
                Modifier.size(28.dp),
                tint = MaterialTheme.colorScheme.secondary
            )
            Column {
                Text(stringResource(R.string.hint_title), style = MaterialTheme.typography.titleMedium)
                Text(
                    stringResource(R.string.hint_text, stringResource(R.string.app_name)),
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
        }
    }
}

/** What was sent last. A tap shows all of it. */
@Composable
private fun Last(files: List<Sending>, open: () -> Unit) {
    val shape = MaterialTheme.shapes.large
    Panel(Modifier.fillMaxWidth().clip(shape), shape, open) {
        Row(Modifier.padding(12.dp), Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
            Thumbnail(files.firstOrNull { it.state is Sending.State.Failed } ?: files.cover(), 60.dp)
            Column(Modifier.weight(1f)) {
                Text(
                    files.singleOrNull()?.name ?: pluralStringResource(R.plurals.many_files, files.size, files.size),
                    style = MaterialTheme.typography.titleMedium,
                    maxLines = 1,
                    overflow = TextOverflow.MiddleEllipsis
                )
                Text(
                    sendingTitle(files),
                    style = MaterialTheme.typography.bodyMedium,
                    color = if (files.any { it.state is Sending.State.Failed }) {
                        MaterialTheme.colorScheme.error
                    } else {
                        MaterialTheme.colorScheme.onSurfaceVariant
                    }
                )
            }
        }
    }
}
