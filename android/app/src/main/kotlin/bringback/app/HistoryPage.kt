package bringback.app

import android.text.format.DateUtils
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.core.net.toUri
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import java.time.LocalDate
import java.time.ZoneId
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Everything that went back and forth, by day, with the time. A tap opens what is on this phone. */
@Composable
fun HistoryPage(open: (Arrived) -> Unit, close: () -> Unit) {
    val history = LocalContext.current.bringback.history
    val all by history.all.collectAsStateWithLifecycle()
    BackHandler(onBack = close)
    Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background)) {
        Glow()
        Column(
            Modifier.fillMaxSize().safeDrawingPadding(),
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            Row(
                Modifier.fillMaxWidth().padding(start = 8.dp, end = 8.dp, top = 12.dp),
                Arrangement.SpaceBetween,
                Alignment.CenterVertically
            ) {
                IconButton(close) { Icon(painterResource(R.drawable.ic_back), stringResource(R.string.back)) }
                if (all.isNotEmpty()) Clear(history)
            }
            Text(
                stringResource(R.string.history),
                Modifier.widthIn(max = 560.dp).fillMaxWidth().padding(horizontal = 20.dp).semantics { heading() },
                style = MaterialTheme.typography.headlineLarge
            )
            if (all.isEmpty()) {
                Box(Modifier.fillMaxSize().padding(32.dp), Alignment.Center) {
                    Text(stringResource(R.string.history_empty), style = MaterialTheme.typography.titleLarge)
                }
            } else {
                Days(all, open)
            }
        }
    }
}

@Composable
private fun Days(all: List<Past>, open: (Arrived) -> Unit) {
    val days = remember(all) { all.byDay(ZoneId.systemDefault()) }
    LazyColumn(
        Modifier.widthIn(max = 560.dp).fillMaxSize(),
        contentPadding = PaddingValues(20.dp, 4.dp, 20.dp, 24.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp)
    ) {
        for ((day, files) in days) {
            item(key = "$day") {
                Text(
                    title(day, files.first().at),
                    Modifier.padding(top = 18.dp, bottom = 2.dp).semantics { heading() },
                    style = MaterialTheme.typography.titleMedium
                )
            }
            items(files, key = { it.id }) { Entry(it, open) }
        }
    }
}

/** Such as "Today, 26 December", in the way this phone writes dates. */
@Composable
private fun title(day: LocalDate, at: Long): String {
    val date = DateUtils.formatDateTime(LocalContext.current, at, DateUtils.FORMAT_SHOW_DATE)
    val today = LocalDate.now()
    return when (day) {
        today -> stringResource(R.string.today, date)
        today.minusDays(1) -> stringResource(R.string.yesterday, date)
        else -> date
    }
}

@Composable
private fun Entry(past: Past, open: (Arrived) -> Unit) {
    val context = LocalContext.current
    val shape = MaterialTheme.shapes.large
    val uri = past.uri?.toUri()
    val picture = uri ?: remember(past) { context.bringback.history.pictureOf(past).toUri() }
    val isSent = past.way == Past.Way.SENT
    val tap = uri?.let { { open(Arrived(past.id, past.name, 1f, past.mimeType, it)) } }
    Panel(Modifier.fillMaxWidth().clip(shape), shape, tap) {
        Row(Modifier.padding(12.dp), Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
            Box(Modifier.size(56.dp)) {
                FilePicture(past.name, picture, Modifier.fillMaxSize().clip(RoundedCornerShape(16.dp)))
                // Up to the Mac, or down from it, as everywhere in this app.
                Box(
                    Modifier.align(Alignment.BottomEnd).offset(5.dp, 5.dp).size(22.dp).clip(SmallWaves)
                        .background(if (isSent) MaterialTheme.berry.wave else MaterialTheme.berry.files),
                    Alignment.Center
                ) {
                    val turn = Modifier.size(16.dp).rotate(if (isSent) -90f else 90f)
                    Icon(painterResource(R.drawable.ic_forward), null, turn, tint = MaterialTheme.berry.onColor)
                }
            }
            Column(Modifier.weight(1f)) {
                Text(
                    past.name,
                    style = MaterialTheme.typography.titleMedium,
                    maxLines = 1,
                    overflow = TextOverflow.MiddleEllipsis
                )
                Text(
                    stringResource(if (isSent) R.string.history_sent else R.string.arrived_text),
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
            Text(
                DateUtils.formatDateTime(context, past.at, DateUtils.FORMAT_SHOW_TIME),
                style = MaterialTheme.typography.labelLarge,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
    }
}

/** Asks once more, because it cannot be undone. */
@Composable
private fun Clear(history: History) {
    var isSure by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    LaunchedEffect(isSure) {
        if (!isSure) return@LaunchedEffect
        delay(5000)
        isSure = false
    }
    TextButton({ if (isSure) scope.launch(Dispatchers.IO) { history.clear() } else isSure = true }) {
        Text(
            stringResource(if (isSure) R.string.history_clear_sure else R.string.history_clear),
            color = MaterialTheme.colorScheme.onSurface,
            style = MaterialTheme.typography.labelLarge
        )
    }
}
