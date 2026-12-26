package bringback.app

import android.text.format.Formatter
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import bringback.app.Sending.State
import bringback.link.TransferException

/** The title that fits what is happening with these files. */
@Composable
fun sendingTitle(files: List<Sending>): String = stringResource(
    when {
        files.any { !it.isOver } || files.isEmpty() -> R.string.sending_title
        files.any { it.state is State.Failed } -> R.string.not_sent_title
        else -> R.string.sent_title
    }
)

@Composable
fun SendingList(files: List<Sending>, modifier: Modifier = Modifier) {
    val app = LocalContext.current.bringback
    DisposableEffect(app) {
        app.watchers++
        onDispose { app.watchers-- }
    }
    LazyColumn(modifier, verticalArrangement = Arrangement.spacedBy(16.dp)) {
        items(files, key = { it.id }) { SendingRow(it) }
    }
}

@Composable
private fun SendingRow(file: Sending) {
    val state = file.state
    Column(
        Modifier.fillMaxWidth().semantics(mergeDescendants = true) {},
        verticalArrangement = Arrangement.spacedBy(6.dp)
    ) {
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(
                file.name,
                Modifier.weight(1f),
                style = MaterialTheme.typography.bodyLarge,
                maxLines = 1,
                overflow = TextOverflow.MiddleEllipsis
            )
            if (state !is State.Failed) {
                Text(
                    describe(state),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
        }
        when (state) {
            is State.Moving -> LinearProgressIndicator(
                progress = { if (state.total == 0L) 1f else state.sent.toFloat() / state.total },
                modifier = Modifier.fillMaxWidth()
            )
            State.Reading, State.Looking -> LinearProgressIndicator(Modifier.fillMaxWidth())
            is State.Failed -> Text(
                explain(state.problem),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.error
            )
            State.Waiting, State.Done -> Unit
        }
    }
}

@Composable
private fun describe(state: State): String = when (state) {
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
