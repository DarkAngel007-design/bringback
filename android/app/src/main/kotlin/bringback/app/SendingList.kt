package bringback.app

import android.text.format.Formatter
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleStartEffect
import bringback.app.Sending.State
import bringback.link.TransferException

/** The title that fits what is happening with these files. */
@Composable
fun sendingTitle(files: List<Sending>): String = stringResource(
    when {
        files.any { !it.isOver } || files.isEmpty() -> R.string.sending_title
        files.all { it.state is State.Failed } -> R.string.none_sent_title
        files.any { it.state is State.Failed } -> R.string.not_sent_title
        else -> R.string.sent_title
    }
)

/** Tells the app that the person can see the files, so a problem needs no notification. */
@Composable
fun Watching() {
    val app = LocalContext.current.bringback
    // Only while it is really on the screen. The app stays in memory long after the person has left.
    LifecycleStartEffect(app) {
        app.watchers++
        onStopOrDispose { app.watchers-- }
    }
}

@Composable
fun SendingRow(file: Sending) {
    val state = file.state
    Row(
        Modifier.fillMaxWidth().semantics(mergeDescendants = true) {},
        horizontalArrangement = Arrangement.spacedBy(16.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Thumbnail(file, 52.dp)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                file.name,
                style = MaterialTheme.typography.bodyLarge,
                fontWeight = FontWeight.Medium,
                maxLines = 1,
                overflow = TextOverflow.MiddleEllipsis
            )
            Text(
                if (state is State.Failed) explain(state.problem) else describe(state),
                style = MaterialTheme.typography.bodyMedium,
                color = if (state is State.Failed) {
                    MaterialTheme.colorScheme.error
                } else {
                    MaterialTheme.colorScheme.onSurfaceVariant
                }
            )
        }
    }
}

@Composable
fun describe(state: State): String = when (state) {
    State.Waiting -> stringResource(R.string.state_waiting)
    State.Reading -> stringResource(R.string.state_reading)
    State.Looking -> stringResource(R.string.state_looking)
    is State.Moving -> {
        val context = LocalContext.current
        stringResource(
            R.string.state_sending,
            Formatter.formatShortFileSize(context, state.sent),
            Formatter.formatShortFileSize(context, state.total)
        )
    }
    State.Done -> stringResource(R.string.state_done)
    is State.Failed -> ""
}

@Composable
private fun explain(problem: TransferException): String {
    val app = stringResource(R.string.app_name)
    return when (problem) {
        is TransferException.Unreachable -> stringResource(R.string.problem_unreachable, app)
        is TransferException.Unreadable -> stringResource(R.string.problem_unreadable, app)
        is TransferException.Changed -> stringResource(R.string.problem_changed)
        is TransferException.Refused -> stringResource(R.string.problem_refused, problem.message, problem.nextStep)
    }
}
