package bringback.app

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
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
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp

/** The screen of a paired phone: send something, and see what was sent. */
@Composable
fun Home(files: List<Sending>, actions: PairingActions) {
    var isAsking by remember { mutableStateOf(false) }
    Watching()
    Column(
        Modifier.fillMaxSize().verticalScroll(rememberScrollState()).safeDrawingPadding(),
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        Column(
            Modifier.widthIn(max = 520.dp).fillMaxWidth().padding(horizontal = 20.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp)
        ) {
            TopRow { isAsking = true }
            StatusCard(files)
            Button(actions.pickFiles, Modifier.fillMaxWidth().height(56.dp)) {
                Text(stringResource(R.string.send_files), style = MaterialTheme.typography.titleMedium)
            }
            if (files.isEmpty()) ShareHint() else Sent(files)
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
private fun TopRow(unpair: () -> Unit) {
    var isOpen by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text(
            stringResource(R.string.app_name),
            Modifier.weight(1f).semantics { heading() },
            style = MaterialTheme.typography.headlineSmall,
            fontWeight = FontWeight.Bold
        )
        Box {
            IconButton({ isOpen = true }) { Icon(painterResource(R.drawable.ic_more), stringResource(R.string.more)) }
            DropdownMenu(isOpen, { isOpen = false }) {
                DropdownMenuItem({ Text(stringResource(R.string.unpair)) }, {
                    isOpen = false
                    unpair()
                })
            }
        }
    }
}

@Composable
private fun StatusCard(files: List<Sending>) {
    val isMoving = files.any { !it.isOver }
    Surface(shape = MaterialTheme.shapes.extraLarge, color = MaterialTheme.colorScheme.surfaceContainerLow) {
        Column(
            Modifier.fillMaxWidth().padding(24.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            Hero(if (isMoving) HeroState.MOVING else HeroState.TOGETHER, Modifier.fillMaxWidth().height(116.dp))
            Text(
                if (files.isEmpty()) stringResource(R.string.paired_title) else sendingTitle(files),
                Modifier.padding(top = 8.dp),
                style = MaterialTheme.typography.titleLarge,
                fontWeight = FontWeight.SemiBold,
                textAlign = TextAlign.Center
            )
            Text(
                stringResource(R.string.paired_text, stringResource(R.string.app_name)),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                textAlign = TextAlign.Center
            )
        }
    }
}

@Composable
private fun ShareHint() {
    Surface(shape = MaterialTheme.shapes.large, color = MaterialTheme.colorScheme.secondaryContainer) {
        Row(
            Modifier.fillMaxWidth().padding(20.dp),
            horizontalArrangement = Arrangement.spacedBy(16.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Icon(painterResource(R.drawable.ic_share), null, Modifier.size(28.dp))
            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(stringResource(R.string.hint_title), fontWeight = FontWeight.SemiBold)
                Text(
                    stringResource(R.string.hint_text, stringResource(R.string.app_name)),
                    style = MaterialTheme.typography.bodyMedium
                )
            }
        }
    }
}

@Composable
private fun Sent(files: List<Sending>) {
    Surface(shape = MaterialTheme.shapes.large, color = MaterialTheme.colorScheme.surfaceContainerLow) {
        Column(Modifier.fillMaxWidth().padding(20.dp), verticalArrangement = Arrangement.spacedBy(18.dp)) {
            files.take(LONGEST_LIST).forEach { SendingRow(it) }
            if (files.size > LONGEST_LIST) {
                Text(
                    stringResource(R.string.and_more, files.size - LONGEST_LIST),
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
        }
    }
}

private const val LONGEST_LIST = 30
