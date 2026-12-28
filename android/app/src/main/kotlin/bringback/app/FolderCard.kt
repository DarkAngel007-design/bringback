package bringback.app

import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Where files from the Mac are kept, and how to change that. */
@Composable
fun FolderCard(modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val folder = context.bringback.folder
    val tree by folder.tree.collectAsStateWithLifecycle()
    val scope = rememberCoroutineScope()
    var isAway by remember { mutableStateOf(false) }
    // The person may have deleted the folder, or taken the memory card out.
    LifecycleResumeEffect(tree) {
        val look = scope.launch { isAway = tree != null && !withContext(Dispatchers.IO) { folder.isThere() } }
        onPauseOrDispose { look.cancel() }
    }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()) {
        if (it != null && !folder.pick(it)) {
            Toast.makeText(context, R.string.folder_not_here, Toast.LENGTH_LONG).show()
        }
    }
    val usual = stringResource(R.string.folder_usual, stringResource(R.string.app_name))
    val name = tree?.let { folder.name } ?: usual
    Panel(modifier.fillMaxWidth()) {
        Row(Modifier.padding(18.dp, 10.dp, 8.dp, 10.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(
                    stringResource(R.string.folder_title),
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
                Text(
                    if (isAway) stringResource(R.string.folder_away, name) else name,
                    style = MaterialTheme.typography.titleMedium,
                    maxLines = 3,
                    overflow = TextOverflow.Ellipsis
                )
            }
            Column(horizontalAlignment = Alignment.End) {
                Choice(stringResource(R.string.folder_change)) { picker.launch(tree) }
                if (tree != null) Choice(stringResource(R.string.folder_reset)) { folder.pick(null) }
            }
        }
    }
}

@Composable
private fun Choice(text: String, onClick: () -> Unit) = TextButton(onClick) {
    Text(text, color = MaterialTheme.colorScheme.onSurface, style = MaterialTheme.typography.labelLarge)
}
