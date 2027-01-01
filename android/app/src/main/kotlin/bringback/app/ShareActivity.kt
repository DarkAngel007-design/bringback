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
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.BottomSheetDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import bringback.link.SentText
import bringback.link.TextSender
import java.io.IOException
import kotlin.time.Duration.Companion.milliseconds
import kotlinx.coroutines.delay

/** A sheet over the app that shares, so the person stays where they are. */
class ShareActivity : ComponentActivity() {
    private enum class Content { CHOOSE, UNAVAILABLE, SENDING, TEXT, NOT_PAIRED, NOTHING }

    private val notifications = registerForActivityResult(ActivityResultContracts.RequestPermission()) {
        // Sending works without it. The person then only misses the progress outside this sheet.
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        val uris = SharedFiles.uris(intent)
        val text = SharedFiles.text(intent)
        // A link opens on the Mac. Other text goes to its clipboard, unless it is too long for that.
        val short = if (uris.isEmpty()) text?.let { SentText.linkIn(it) ?: SentText.of(it) } else null
        val content = when {
            !isPaired() -> Content.NOT_PAIRED
            uris.isEmpty() && text == null -> Content.NOTHING
            uris.isNotEmpty() || (text != null && SentText.linkIn(text) != null) -> Content.CHOOSE
            short != null -> Content.TEXT
            else -> Content.SENDING
        }
        // Not again after the phone was turned.
        if (content == Content.SENDING && savedInstanceState == null) {
            bringback.send(uris, text)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                notifications.launch(Manifest.permission.POST_NOTIFICATIONS)
            }
        }
        setContent { BringbackTheme { Sheet(content, short) } }
    }

    private fun isPaired(): Boolean = try {
        bringback.pairedMac.load() != null
    } catch (_: IOException) {
        false
    }

    @OptIn(ExperimentalMaterial3Api::class)
    @Composable
    private fun Sheet(content: Content, text: SentText?) {
        ModalBottomSheet(
            ::finish,
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
            dragHandle = null
        ) {
            Box {
                Glow(Modifier.matchParentSize(), down = 0.26f)
                Page(content, text)
            }
        }
    }

    @OptIn(ExperimentalMaterial3Api::class)
    @Composable
    private fun Page(content: Content, text: SentText?) {
        // With large letters or on its side, the sheet can be taller than the phone.
        Column(
            Modifier.fillMaxWidth().verticalScroll(rememberScrollState())
                .padding(horizontal = 24.dp).padding(bottom = 24.dp),
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            BottomSheetDefaults.DragHandle()
            Column(Modifier.fillMaxWidth(), Arrangement.spacedBy(20.dp)) {
                val app = stringResource(R.string.app_name)
                var page by rememberSaveable { mutableStateOf(content) }
                fun transfer(action: String?) {
                    bringback.send(SharedFiles.uris(intent), SharedFiles.text(intent), action)
                    page = Content.SENDING
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        notifications.launch(Manifest.permission.POST_NOTIFICATIONS)
                    }
                }
                when (page) {
                    Content.CHOOSE -> {
                        Title("Share with your Mac")
                        val media = SharedFiles.uris(intent)
                        val preview = text?.text ?: SharedFiles.text(intent) ?: resources.getQuantityString(
                            R.plurals.notify_sending,
                            media.size,
                            media.size
                        )
                        Text(preview, maxLines = 3, overflow = TextOverflow.Ellipsis)
                        BigButton("Open on my Mac", {
                            if (media.isEmpty()) page = Content.TEXT else transfer("open")
                        })
                        BigButton("Transcribe on my Mac", {
                            if (media.isEmpty()) page = Content.UNAVAILABLE else transfer("transcribe")
                        })
                        if (media.isNotEmpty()) BigButton("Save on my Mac", { transfer(null) })
                    }
                    Content.UNAVAILABLE -> {
                        Title("Only a link was shared")
                        Text("For a transcript, share the audio or video file from the source app or Files.")
                        BigButton("Open on my Mac", { page = Content.TEXT })
                        BigButton(stringResource(R.string.done), ::finish)
                    }
                    Content.SENDING -> Progress()
                    Content.TEXT -> if (text != null) TextProgress(text)
                    Content.NOT_PAIRED -> {
                        Title(stringResource(R.string.not_paired_title))
                        Text(stringResource(R.string.not_paired_text, app))
                        BigButton(stringResource(R.string.open_app, app), ::openApp)
                    }
                    Content.NOTHING -> {
                        Title(stringResource(R.string.nothing_shared_title))
                        Text(stringResource(R.string.nothing_shared_text))
                        BigButton(stringResource(R.string.done), ::finish)
                    }
                }
            }
        }
    }

    @Composable
    private fun Progress() {
        val files by bringback.queue.files.collectAsStateWithLifecycle()
        val isAllSent = files.isAllSent
        Watching()
        Box(Modifier.fillMaxWidth(), Alignment.Center) {
            WavePicture(files, 200.dp, Modifier.padding(vertical = 12.dp))
            if (isAllSent) Confetti(Modifier.size(200.dp))
        }
        Details(files, ::finish) {
            bringback.queue.stop()
            finish()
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

    /** Usually over in a moment. */
    @Composable
    private fun TextProgress(text: SentText) {
        var end by rememberSaveable { mutableStateOf<TextSender.End?>(null) }
        val feel = LocalHapticFeedback.current
        LaunchedEffect(text) {
            if (end == null) end = bringback.sendText(text)
            if (end != TextSender.End.THERE) return@LaunchedEffect
            feel.performHapticFeedback(HapticFeedbackType.Confirm)
            delay(1200.milliseconds)
            finish()
        }
        Title(stringResource(end?.words(text) ?: R.string.sending_title))
        Text(text.text, maxLines = 3, overflow = TextOverflow.Ellipsis)
        if (end != null && end != TextSender.End.THERE) BigButton(stringResource(R.string.done), ::finish)
    }

    /** The person has seen these files here, so the app does not show them in large again. */
    override fun finish() {
        bringback.saw(bringback.queue.files.value)
        super.finish()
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
