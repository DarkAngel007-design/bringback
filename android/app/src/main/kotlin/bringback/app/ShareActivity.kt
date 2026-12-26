package bringback.app

import android.Manifest
import android.content.Intent
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import java.io.IOException
import kotlin.time.Duration.Companion.milliseconds
import kotlinx.coroutines.delay

/** A sheet over the app that shares, so the person stays where they are. */
class ShareActivity : ComponentActivity() {
    private enum class Content { SENDING, NOT_PAIRED, NOTHING }

    private val notifications = registerForActivityResult(ActivityResultContracts.RequestPermission()) {
        // Sending works without it. The person then only misses the progress outside this sheet.
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        val uris = SharedFiles.uris(intent)
        val text = SharedFiles.text(intent)
        val content = when {
            !isPaired() -> Content.NOT_PAIRED
            uris.isEmpty() && text == null -> Content.NOTHING
            else -> Content.SENDING
        }
        // Not again after the phone was turned.
        if (content == Content.SENDING && savedInstanceState == null) {
            bringback.send(uris, text)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                notifications.launch(Manifest.permission.POST_NOTIFICATIONS)
            }
        }
        setContent { BringbackTheme { Sheet(content) } }
    }

    private fun isPaired(): Boolean = try {
        bringback.pairedMac.load() != null
    } catch (_: IOException) {
        false
    }

    @OptIn(ExperimentalMaterial3Api::class)
    @Composable
    private fun Sheet(content: Content) {
        ModalBottomSheet(::finish, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
            Column(
                Modifier.fillMaxWidth().padding(horizontal = 24.dp).padding(bottom = 24.dp),
                verticalArrangement = Arrangement.spacedBy(20.dp)
            ) {
                val app = stringResource(R.string.app_name)
                when (content) {
                    Content.SENDING -> Progress()
                    Content.NOT_PAIRED -> {
                        Title(stringResource(R.string.not_paired_title))
                        Text(stringResource(R.string.not_paired_text, app))
                        Button(::openApp, Modifier.fillMaxWidth()) { Text(stringResource(R.string.open_app, app)) }
                    }
                    Content.NOTHING -> {
                        Title(stringResource(R.string.nothing_shared_title))
                        Text(stringResource(R.string.nothing_shared_text))
                        Button(::finish, Modifier.fillMaxWidth()) { Text(stringResource(R.string.done)) }
                    }
                }
            }
        }
    }

    @Composable
    private fun Progress() {
        val files by bringback.queue.files.collectAsStateWithLifecycle()
        val isOver = files.isNotEmpty() && files.all { it.isOver }
        val isAllSent = isOver && files.all { it.state is Sending.State.Done }
        Watching()
        SendingSummary(files, isAllSent)
        TextButton(::finish, Modifier.fillMaxWidth()) {
            Text(stringResource(if (isOver) R.string.done else R.string.hide))
        }
        val feel = LocalHapticFeedback.current
        LaunchedEffect(isAllSent) {
            if (isAllSent) {
                feel.performHapticFeedback(HapticFeedbackType.Confirm)
                // Long enough to read, and then out of the way.
                delay(1800.milliseconds)
                finish()
            }
        }
    }

    @Composable
    private fun Title(text: String) {
        Text(text, Modifier.semantics { heading() }, style = MaterialTheme.typography.headlineSmall)
    }

    private fun openApp() {
        startActivity(Intent(this, MainActivity::class.java))
        finish()
    }
}
