package bringback.app

import android.graphics.BitmapFactory
import android.os.Bundle
import android.text.format.DateUtils
import android.util.Log
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.core.app.NotificationManagerCompat
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import java.io.File
import java.io.IOException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Who was at the Mac while it was locked. A notification opens it, and the Remote tab. See decision 061. */
class AlertsActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent {
            BringbackTheme {
                Surface(color = MaterialTheme.colorScheme.background) {
                    AlertsPage(bringback.alerts, bringback.evidence, ::finish)
                }
            }
        }
    }

    override fun onResume() {
        super.onResume()
        NotificationManagerCompat.from(this).cancel(ConnectionService.GUARD)
    }
}

@Composable
private fun AlertsPage(alerts: Alerts, evidence: Evidence, close: () -> Unit) {
    val all by alerts.all.collectAsStateWithLifecycle()
    LaunchedEffect(Unit) { withContext(Dispatchers.IO) { alerts.load() } }
    Box(Modifier.fillMaxSize()) {
        Glow()
        Column(Modifier.fillMaxSize().safeDrawingPadding(), horizontalAlignment = Alignment.CenterHorizontally) {
            Row(
                Modifier.widthIn(max = 560.dp).fillMaxWidth().padding(start = 20.dp, end = 8.dp, top = 24.dp),
                Arrangement.SpaceBetween,
                Alignment.CenterVertically
            ) {
                Text(
                    stringResource(R.string.alerts),
                    Modifier.weight(1f).semantics { heading() },
                    style = MaterialTheme.typography.headlineLarge
                )
                if (all.isNotEmpty()) {
                    DeleteAll {
                        alerts.clear()
                        evidence.tidy(all = true)
                    }
                }
            }
            if (all.isEmpty()) {
                Box(Modifier.weight(1f).padding(32.dp), Alignment.Center) {
                    Text(stringResource(R.string.alerts_empty), style = MaterialTheme.typography.titleLarge)
                }
            } else {
                LazyColumn(
                    Modifier.weight(1f).widthIn(max = 560.dp),
                    contentPadding = PaddingValues(20.dp),
                    verticalArrangement = Arrangement.spacedBy(16.dp)
                ) {
                    if (all.any { it.photo != null }) {
                        item { Text(stringResource(R.string.alerts_kept), style = MaterialTheme.typography.bodyMedium) }
                    }
                    items(all, { it.id }) { VisitCard(it, evidence) }
                }
            }
            Box(Modifier.widthIn(max = 560.dp).padding(horizontal = 20.dp, vertical = 12.dp)) {
                QuietButton(stringResource(R.string.back), close)
            }
        }
    }
}

/** Asks once more in the same place, because there is no way back. */
@Composable
private fun DeleteAll(delete: () -> Unit) {
    var isSure by remember { mutableStateOf(false) }
    LaunchedEffect(isSure) {
        delay(3_000)
        isSure = false
    }
    TextButton({ if (isSure) delete() else isSure = true }) {
        Text(stringResource(if (isSure) R.string.alerts_sure else R.string.alerts_delete))
    }
}

@Composable
private fun VisitCard(visit: Visit, evidence: Evidence) {
    val picture by produceState<ImageBitmap?>(null, visit.photo) {
        value = visit.photo?.let { withContext(Dispatchers.IO) { it.picture()?.asImageBitmap() } }
    }
    val time = DateUtils.formatDateTime(
        LocalContext.current,
        visit.at,
        DateUtils.FORMAT_SHOW_WEEKDAY or DateUtils.FORMAT_SHOW_DATE or DateUtils.FORMAT_SHOW_TIME
    )
    Panel(Modifier.fillMaxWidth()) {
        Column {
            val shown = picture
            if (visit.photo != null) {
                val name = stringResource(R.string.alert_photo)
                Box(Modifier.fillMaxWidth().aspectRatio(16f / 9)) {
                    if (shown != null) Image(shown, name, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                }
            }
            Column(Modifier.padding(18.dp), Arrangement.spacedBy(2.dp)) {
                Text(stringResource(visit.what.words()), style = MaterialTheme.typography.titleMedium)
                Text(time, style = MaterialTheme.typography.bodyMedium)
                if (visit.photo == null) {
                    Text(stringResource(R.string.alert_no_photo), style = MaterialTheme.typography.bodyMedium)
                }
            }
            if (visit.photo != null) PassOn(visit, evidence)
        }
    }
}

/** To send it to somebody, or to keep it for longer than this page does. */
@Composable
private fun PassOn(visit: Visit, evidence: Evidence) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var isSaved by rememberSaveable { mutableStateOf(false) }
    var isBusy by remember { mutableStateOf(false) }
    fun begin(failed: Int, work: suspend () -> Unit) {
        if (isBusy) return
        isBusy = true
        scope.launch {
            try {
                work()
            } catch (error: IOException) {
                Log.w("Alerts", "Could not pass on a photo", error)
                Toast.makeText(context, failed, Toast.LENGTH_LONG).show()
            } finally {
                isBusy = false
            }
        }
    }
    Row(Modifier.padding(start = 6.dp, end = 6.dp, bottom = 8.dp)) {
        Small(R.string.alert_share, R.drawable.ic_share) {
            begin(R.string.alert_share_failed) {
                context.startActivity(withContext(Dispatchers.IO) { evidence.share(visit) })
            }
        }
        if (isSaved) {
            Small(R.string.alert_saved, R.drawable.ic_check, null)
        } else {
            Small(R.string.alert_save, R.drawable.ic_save) {
                begin(R.string.alert_save_failed) {
                    withContext(Dispatchers.IO) { evidence.save(visit) }
                    isSaved = true
                    Toast.makeText(context, R.string.alert_saved_text, Toast.LENGTH_LONG).show()
                }
            }
        }
    }
}

/** Without [onClick], it only says that something was done. */
@Composable
private fun Small(text: Int, icon: Int, onClick: (() -> Unit)?) {
    val ink = MaterialTheme.colorScheme.onSurface
    TextButton(
        onClick ?: {},
        enabled = onClick != null,
        colors = ButtonDefaults.textButtonColors(contentColor = ink, disabledContentColor = ink.copy(alpha = 0.7f))
    ) {
        Icon(painterResource(icon), null, Modifier.size(20.dp))
        Text(stringResource(text), Modifier.padding(start = 8.dp), style = MaterialTheme.typography.labelLarge)
    }
}

/** Null if the photo is damaged. */
fun File.picture() = BitmapFactory.decodeFile(path)
