package bringback.app

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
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
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import bringback.link.JobState
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

private enum class Showing { HOLDING, SENDING, MY_MAC, TABS }

/** The screens of a paired phone: pick something to send, see how it is going, or part ways. */
@Composable
fun Home(transfers: Transfers, actions: PairingActions) {
    val app = LocalContext.current.bringback
    val files = transfers.sent
    val scope = rememberCoroutineScope()
    var isMyMacOpen by rememberSaveable { mutableStateOf(false) }
    var tab by rememberSaveable { mutableStateOf(Tab.SEND) }
    val jobState by app.jobState.collectAsStateWithLifecycle()
    Watching()
    // A tap on "Your Mac needs your OK".
    LaunchedEffect(app.wantsRemote) {
        if (app.wantsRemote) tab = Tab.REMOTE
        app.wantsRemote = false
    }
    val showing = when {
        app.picked.isNotEmpty() -> Showing.HOLDING
        files.isNews(app.seen) -> Showing.SENDING
        isMyMacOpen -> Showing.MY_MAC
        else -> Showing.TABS
    }
    Swap(showing, "home") {
        when (it) {
            Showing.HOLDING -> if (app.picked.isNotEmpty()) {
                HoldPage(
                    app.picked,
                    send = {
                        app.send(app.picked)
                        scope.launch {
                            // Until the service has them, or home would flash up in between.
                            withTimeoutOrNull(3.seconds) { app.queue.files.first { it.isNews(app.seen) } }
                            app.picked = emptyList()
                        }
                    },
                    cancel = { app.picked = emptyList() }
                )
            }
            Showing.SENDING -> SendingPage(files, hide = { app.saw(files) }, cancel = app.queue::stop)
            Showing.MY_MAC -> MyMac({ isMyMacOpen = false }, actions.unpair)
            Showing.TABS -> WithTabs(tab, jobState == JobState.AWAITING_APPROVAL, { tab = it }) {
                Swap(tab, "tab") { now ->
                    when (now) {
                        Tab.SEND -> Start(
                            transfers,
                            actions,
                            openMac = { isMyMacOpen = true },
                            openFiles = { app.seen = emptySet() }
                        )
                        Tab.REMOTE -> RemotePage(app.remote) { tab = Tab.SEND }
                        Tab.HISTORY -> HistoryPage(actions.open) { tab = Tab.SEND }
                    }
                }
            }
        }
    }
    val isHome = showing == Showing.TABS && tab == Tab.SEND
    if (isHome) TidyUp(transfers)
    Landing(transfers.arrived, isAllowed = isHome)
}

/** Files that are over stay on the home screen just long enough to be seen. Then they are in the history. */
@Composable
private fun TidyUp(transfers: Transfers) {
    val app = LocalContext.current.bringback
    val arrived = transfers.arrived.filter { it.uri != null }.map { it.id }.toSet()
    LaunchedEffect(arrived) {
        if (arrived.isEmpty()) return@LaunchedEffect
        delay(LONG_ENOUGH)
        app.arrivals.putAway(arrived)
    }
    val isOver = transfers.sent.isNotEmpty() && transfers.sent.all { it.isOver }
    LaunchedEffect(isOver) {
        if (!isOver) return@LaunchedEffect
        delay(LONG_ENOUGH)
        app.saw(app.queue.files.value)
    }
}

private val LONG_ENOUGH = 8.seconds

@Composable
private fun Start(transfers: Transfers, actions: PairingActions, openMac: () -> Unit, openFiles: () -> Unit) {
    val putAway = LocalContext.current.bringback.putAway
    Stage(
        above = {
            Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                Row(
                    Modifier.fillMaxWidth(),
                    Arrangement.spacedBy(12.dp),
                    Alignment.CenterVertically
                ) {
                    Box(Modifier.weight(1f)) { PairedChip(openMac) }
                    ShadeButton(Modifier.popIn())
                }
                Text(
                    stringResource(R.string.home_title),
                    Modifier.popIn(1).semantics { heading() },
                    style = MaterialTheme.typography.headlineLarge
                )
            }
        },
        below = {
            Column {
                Ways(actions)
                WhileNew(transfers.arrived.ifEmpty { null }) { FromMac(it.first(), it.size, actions.open) }
                WhileNew(transfers.sent.takeIf { sent -> sent.any { it.id !in putAway } }) { Last(it, openFiles) }
            }
        },
        hasFloaters = true
    ) {
        Box(Modifier.popIn(2)) {
            WaveButton(stringResource(R.string.send_something), 240.dp, actions.pickFiles) { ArrowUp(96.dp) }
        }
    }
}

/** Makes room for [item], and closes the gap smoothly when it is null again. */
@Composable
private fun <T : Any> WhileNew(item: T?, content: @Composable (T) -> Unit) {
    // Still drawn while it leaves.
    var last by remember { mutableStateOf(item) }
    if (item != null && item != last) last = item
    AnimatedVisibility(
        item != null,
        enter = expandVertically() + fadeIn(),
        exit = shrinkVertically() + fadeOut()
    ) {
        Box(Modifier.padding(top = 12.dp)) { last?.let { content(it) } }
    }
}

/** Says whether the Mac is there right now, and leads to it. */
@Composable
private fun PairedChip(open: () -> Unit) {
    val app = LocalContext.current.bringback
    val isWaiting by app.isWaiting.collectAsStateWithLifecycle()
    val state = app.connection?.state?.collectAsStateWithLifecycle()?.value ?: StayConnected.State.Looking
    val color = when (state) {
        is StayConnected.State.Here -> if (isWaiting) Color(0xFFFFC043) else Color(0xFF19C964)
        StayConnected.State.Looking -> Color(0xFFFFC043)
        StayConnected.State.Away -> MaterialTheme.colorScheme.outline
        is StayConnected.State.Trouble -> MaterialTheme.colorScheme.error
    }
    val dot by animateColorAsState(color, label = "dot")
    Panel(Modifier.popIn(), CircleShape, open) {
        Row(
            Modifier.heightIn(min = 48.dp).padding(start = 16.dp, end = 10.dp).animateContentSize(),
            Arrangement.spacedBy(8.dp),
            Alignment.CenterVertically
        ) {
            Canvas(Modifier.size(10.dp)) { drawCircle(dot) }
            Text(
                stringResource(state.words(isWaiting)),
                Modifier.semantics { liveRegion = LiveRegionMode.Polite },
                style = MaterialTheme.typography.labelLarge
            )
            Icon(painterResource(R.drawable.ic_forward), null, Modifier.size(18.dp))
        }
    }
}

/** The latest file from the Mac. A tap opens it. */
@Composable
private fun FromMac(file: Arrived, count: Int, open: (Arrived) -> Unit) {
    val shape = MaterialTheme.shapes.large
    val hasArrived = file.uri != null
    Panel(Modifier.popIn(6).fillMaxWidth().clip(shape), shape, if (hasArrived) ({ open(file) }) else null) {
        Row(Modifier.padding(12.dp), Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
            Box(Modifier.size(60.dp).clip(RoundedCornerShape(17.dp))) {
                FilePicture(file.name, file.uri, Modifier.fillMaxSize())
            }
            Column(Modifier.weight(1f)) {
                Text(
                    file.name,
                    style = MaterialTheme.typography.titleMedium,
                    maxLines = 1,
                    overflow = TextOverflow.MiddleEllipsis
                )
                Text(
                    when {
                        !hasArrived -> stringResource(R.string.arriving_text, (file.progress * 100).toInt())
                        count > 1 -> pluralStringResource(R.plurals.arrived_more, count - 1, count - 1)
                        else -> stringResource(R.string.arrived_text)
                    },
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
            if (!hasArrived) WaveRing({ file.progress }, Modifier.size(34.dp))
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
