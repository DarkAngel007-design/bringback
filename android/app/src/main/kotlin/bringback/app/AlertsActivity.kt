package bringback.app

import android.graphics.BitmapFactory
import android.os.Bundle
import android.text.format.DateUtils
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
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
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
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.core.app.NotificationManagerCompat
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import java.io.File
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

/** Who was at the Mac while it was locked. A notification opens it, and the Remote tab. See decision 061. */
class AlertsActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent {
            BringbackTheme {
                Surface(color = MaterialTheme.colorScheme.background) { AlertsPage(bringback.alerts, ::finish) }
            }
        }
    }

    override fun onResume() {
        super.onResume()
        NotificationManagerCompat.from(this).cancel(ConnectionService.GUARD)
    }
}

@Composable
private fun AlertsPage(alerts: Alerts, close: () -> Unit) {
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
                if (all.isNotEmpty()) DeleteAll(alerts)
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
                    items(all, { it.id }) { VisitCard(it) }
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
private fun DeleteAll(alerts: Alerts) {
    var isSure by remember { mutableStateOf(false) }
    LaunchedEffect(isSure) {
        delay(3_000)
        isSure = false
    }
    TextButton({ if (isSure) alerts.clear() else isSure = true }) {
        Text(stringResource(if (isSure) R.string.alerts_sure else R.string.alerts_delete))
    }
}

@Composable
private fun VisitCard(visit: Visit) {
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
        }
    }
}

/** Null if the photo is damaged. */
fun File.picture() = BitmapFactory.decodeFile(path)
