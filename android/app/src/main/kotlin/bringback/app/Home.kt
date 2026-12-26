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
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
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

private enum class Showing { HOME, SENDING, MY_MAC }

/** The screens of a paired phone: pick something to send, see how it is going, or part ways. */
@Composable
fun Home(files: List<Sending>, actions: PairingActions) {
    val app = LocalContext.current.bringback
    var isMyMacOpen by rememberSaveable { mutableStateOf(false) }
    Watching()
    val showing = when {
        files.isNews(app.seen) -> Showing.SENDING
        isMyMacOpen -> Showing.MY_MAC
        else -> Showing.HOME
    }
    Swap(showing, "home") {
        when (it) {
            Showing.SENDING -> SendingPage(files) { app.seen = files.looks() }
            Showing.MY_MAC -> MyMac({ isMyMacOpen = false }, actions.unpair)
            Showing.HOME -> Start(files, actions, { isMyMacOpen = true }, { app.seen = emptySet() })
        }
    }
}

@Composable
private fun Start(files: List<Sending>, actions: PairingActions, openMac: () -> Unit, openFiles: () -> Unit) {
    Stage(
        above = {
            Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                PairedChip(openMac)
                Text(
                    stringResource(R.string.home_title),
                    Modifier.popIn(1).semantics { heading() },
                    style = MaterialTheme.typography.headlineLarge
                )
            }
        },
        below = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Ways(actions)
                if (files.isNotEmpty()) Last(files, openFiles)
            }
        },
        hasFloaters = true
    ) {
        Box(Modifier.popIn(2)) {
            WaveButton(stringResource(R.string.send_something), 240.dp, actions.pickFiles) { ArrowUp(96.dp) }
        }
    }
}

/** Says that all is well, and leads to the Mac. */
@Composable
private fun PairedChip(open: () -> Unit) {
    Panel(Modifier.popIn(), CircleShape, open) {
        Row(
            Modifier.heightIn(min = 48.dp).padding(start = 16.dp, end = 10.dp),
            Arrangement.spacedBy(8.dp),
            Alignment.CenterVertically
        ) {
            Canvas(Modifier.size(10.dp)) { drawCircle(Color(0xFF19C964)) }
            Text(stringResource(R.string.paired_title), style = MaterialTheme.typography.labelLarge)
            Icon(painterResource(R.drawable.ic_forward), null, Modifier.size(18.dp))
        }
    }
}

@Composable
private fun Ways(actions: PairingActions) {
    val berry = MaterialTheme.berry
    // All three as tall as the tallest, also with very large letters.
    Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min), Arrangement.spacedBy(10.dp)) {
        val same = Modifier.weight(1f).fillMaxHeight()
        Tile(stringResource(R.string.photos), R.drawable.ic_photos, berry.photos, same.popIn(3), actions.pickPhotos)
        Tile(stringResource(R.string.files), R.drawable.ic_file, berry.files, same.popIn(4), actions.pickFiles)
        Tile(stringResource(R.string.copied), R.drawable.ic_copied, berry.copied, same.popIn(5), actions.sendCopied)
    }
}

/** What was sent last. A tap shows all of it. */
@Composable
private fun Last(files: List<Sending>, open: () -> Unit) {
    val shape = MaterialTheme.shapes.large
    Panel(Modifier.popIn(6).fillMaxWidth().clip(shape), shape, open) {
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
