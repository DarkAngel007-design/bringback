package bringback.app

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp

/** What can be open below the picture, or next to it. The later ones are reached through [MORE]. */
enum class Drawer(val title: Int, val icon: Int, val isInMore: Boolean = false) {
    TYPE(R.string.control_keyboard, R.drawable.ic_keyboard),
    SHORTCUTS(R.string.tab_shortcuts, R.drawable.ic_shortcuts),
    APPS(R.string.tab_apps, R.drawable.ic_apps),
    MORE(R.string.tab_more, R.drawable.ic_more),
    SOUND(R.string.tab_sound, R.drawable.ic_volume, true),
    MENU(R.string.tab_menu, R.drawable.ic_menu, true),
    KEYS(R.string.tab_keys, R.drawable.ic_command, true)
}

/** How the few buttons that are always there lie: below the picture, beside it as a list, or beside it as icons. */
enum class Place { ROW, LIST, STRIP }

/** The five things that people do with the Mac. Everything else is one step further, so that these can be large. */
@Composable
fun Bar(place: Place, drawer: Drawer?, open: (Drawer) -> Unit, snip: () -> Unit) {
    val items = listOf(Drawer.TYPE, Drawer.SHORTCUTS, Drawer.APPS, null, Drawer.MORE)
    val all = items.map { which ->
        @Composable { modifier: Modifier ->
            val icon = which?.icon ?: R.drawable.ic_snip
            val name = stringResource(which?.title ?: R.string.snip)
            val isOn = which != null && (drawer == which || which == Drawer.MORE && drawer?.isInMore == true)
            val act = { if (which == null) snip() else open(which) }
            when (place) {
                Place.ROW -> Tab(icon, name, isOn, modifier, act)
                Place.LIST -> Line(icon, name, isOn, act)
                Place.STRIP -> Slim(icon, name, isOn, act)
            }
        }
    }
    when (place) {
        Place.ROW -> Row(Modifier.fillMaxWidth().padding(8.dp, 6.dp, 8.dp, 10.dp), Arrangement.spacedBy(4.dp)) {
            for (item in all) item(Modifier.weight(1f))
        }
        Place.LIST -> Column(verticalArrangement = Arrangement.spacedBy(8.dp)) { for (item in all) item(Modifier) }
        Place.STRIP -> for (item in all) item(Modifier)
    }
}

/** A picture above a word, for thumbs. */
@Composable
fun Tab(icon: Int, name: String, isOn: Boolean, modifier: Modifier, onClick: () -> Unit) {
    val berry = MaterialTheme.berry
    val ink = if (isOn) berry.onColor else Color.White
    Column(
        modifier.clip(RoundedCornerShape(18.dp)).background(if (isOn) berry.wave else Color.Transparent)
            .clickable(role = Role.Tab, onClick = onClick)
            .semantics { selected = isOn }
            .padding(vertical = 9.dp),
        Arrangement.spacedBy(4.dp),
        Alignment.CenterHorizontally
    ) {
        Icon(painterResource(icon), null, Modifier.size(24.dp), ink)
        Text(name, color = ink, style = MaterialTheme.typography.labelMedium, maxLines = 1)
    }
}

/** The same next to each other, where there is room for it. */
@Composable
private fun Line(icon: Int, name: String, isOn: Boolean, onClick: () -> Unit) {
    val berry = MaterialTheme.berry
    val ink = if (isOn) berry.onColor else Color.White
    Row(
        Modifier.fillMaxWidth().heightIn(min = 50.dp).clip(RoundedCornerShape(18.dp))
            .background(if (isOn) berry.wave else KEY)
            .clickable(role = Role.Tab, onClick = onClick)
            .semantics { selected = isOn }
            .padding(horizontal = 16.dp),
        Arrangement.spacedBy(14.dp),
        Alignment.CenterVertically
    ) {
        Icon(painterResource(icon), null, Modifier.size(22.dp), ink)
        Text(name, color = ink, style = MaterialTheme.typography.titleSmall, maxLines = 1)
    }
}

/** What concerns the picture itself, and the way out. */
class ViewTools(
    val zoom: Float,
    val display: Int,
    val displays: Int,
    val closer: () -> Unit,
    val nextDisplay: () -> Unit,
    val turn: () -> Unit,
    val close: () -> Unit
)

/** [signs] are for what goes on unseen. */
@Composable
fun ViewRow(place: Place, view: ViewTools, signs: @Composable () -> Unit) {
    val zoom = stringResource(R.string.tab_zoom, view.zoom)
    val display = stringResource(R.string.tab_display, view.display + 1)
    val close = stringResource(R.string.control_close)
    val rotate = stringResource(R.string.control_rotate)
    if (place == Place.ROW) {
        Row(Modifier.fillMaxWidth().padding(12.dp, 8.dp), Arrangement.spacedBy(8.dp)) {
            Round(R.drawable.ic_close, close, onClick = view.close)
            // With both signs and a second display, a small phone needs another line.
            FlowRow(
                Modifier.weight(1f),
                Arrangement.spacedBy(8.dp, Alignment.End),
                Arrangement.spacedBy(8.dp)
            ) {
                signs()
                if (view.displays > 1) Pill(R.drawable.ic_displays, display, view.nextDisplay)
                Pill(R.drawable.ic_zoom, zoom, view.closer)
                Round(R.drawable.ic_rotate, rotate, onClick = view.turn)
            }
        }
        return
    }
    if (place == Place.STRIP) {
        Slim(R.drawable.ic_zoom, zoom, onClick = view.closer)
        Slim(R.drawable.ic_rotate, rotate, onClick = view.turn)
        return
    }
    val all = listOfNotNull<@Composable (Modifier) -> Unit>(
        { Tab(R.drawable.ic_close, close, false, it, view.close) },
        { Tab(R.drawable.ic_zoom, zoom, false, it, view.closer) },
        if (view.displays > 1) ({ Tab(R.drawable.ic_displays, display, false, it, view.nextDisplay) }) else null,
        { Tab(R.drawable.ic_rotate, rotate, false, it, view.turn) }
    )
    Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) { for (tab in all) tab(Modifier.weight(1f)) }
}

/** The way out and the other display come before everything else in the strip, because the rest of it scrolls. */
@Composable
fun StripTop(view: ViewTools) {
    Slim(R.drawable.ic_close, stringResource(R.string.control_close), onClick = view.close)
    if (view.displays > 1) {
        Slim(R.drawable.ic_displays, stringResource(R.string.tab_display, view.display + 1), onClick = view.nextDisplay)
    }
}

/** Only the picture. Whoever makes the sidebar this narrow knows it from the list. */
@Composable
fun Slim(icon: Int, name: String, isOn: Boolean = false, onClick: () -> Unit) {
    val berry = MaterialTheme.berry
    Box(
        Modifier.fillMaxWidth().heightIn(min = 48.dp).clip(RoundedCornerShape(18.dp))
            .background(if (isOn) berry.wave else Color.Transparent)
            .clickable(role = Role.Button, onClick = onClick)
            .semantics {
                contentDescription = name
                selected = isOn
            },
        Alignment.Center
    ) { Icon(painterResource(icon), null, Modifier.size(24.dp), if (isOn) berry.onColor else Color.White) }
}

@Composable
fun Round(icon: Int, name: String, isOn: Boolean = false, onClick: () -> Unit) {
    val berry = MaterialTheme.berry
    Box(
        Modifier.size(48.dp).clip(CircleShape).background(if (isOn) berry.wave else KEY)
            .clickable(role = Role.Button, onClick = onClick)
            .semantics { contentDescription = name },
        Alignment.Center
    ) { Icon(painterResource(icon), null, Modifier.size(22.dp), if (isOn) berry.onColor else Color.White) }
}

@Composable
private fun Pill(icon: Int, name: String, onClick: () -> Unit) {
    Row(
        Modifier.heightIn(
            min = 48.dp
        ).clip(CircleShape).background(KEY).clickable(role = Role.Button, onClick = onClick)
            .padding(horizontal = 14.dp),
        Arrangement.spacedBy(8.dp),
        Alignment.CenterVertically
    ) {
        Icon(painterResource(icon), null, Modifier.size(20.dp), Color.White)
        Text(name, color = Color.White, style = MaterialTheme.typography.labelLarge, maxLines = 1)
    }
}

/** One thing at a time, on a ground of its own, with its name and the way back. */
@Composable
fun DrawerPage(
    drawer: Drawer,
    modifier: Modifier,
    hasTitle: Boolean,
    back: () -> Unit,
    close: () -> Unit,
    content: @Composable () -> Unit
) {
    Column(modifier.clip(RoundedCornerShape(24.dp)).background(GROUND).padding(14.dp)) {
        if (hasTitle) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                if (drawer.isInMore) Way(R.drawable.ic_back, stringResource(R.string.back), back)
                Text(
                    stringResource(drawer.title),
                    Modifier.weight(1f).padding(start = 6.dp).semantics { heading() },
                    color = Color.White,
                    style = MaterialTheme.typography.titleLarge,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
                Way(R.drawable.ic_close, stringResource(R.string.drawer_close), close)
            }
            Spacer(Modifier.size(8.dp))
        }
        content()
    }
}

@Composable
private fun Way(icon: Int, name: String, onClick: () -> Unit) {
    Box(
        Modifier.size(44.dp).clip(CircleShape).clickable(role = Role.Button, onClick = onClick)
            .semantics { contentDescription = name },
        Alignment.Center
    ) { Icon(painterResource(icon), null, Modifier.size(22.dp), Color.White.copy(alpha = 0.8f)) }
}

/** What is needed now and then, as large tiles, so many next to each other. [isPad] is the trackpad without a picture. */
@Composable
fun MorePage(
    columns: Int,
    privacy: Privacy,
    hasSound: Boolean,
    isPad: Boolean,
    choosePad: (Boolean) -> Unit,
    open: (Drawer) -> Unit
) {
    val pages = listOf(Drawer.SOUND, Drawer.MENU, Drawer.KEYS).map { which ->
        @Composable { modifier: Modifier ->
            val act = Modifier.clickable(role = Role.Button) { open(which) }
            Big(which.icon, stringResource(which.title), which == Drawer.SOUND && hasSound, modifier, act)
        }
    }
    val switches = listOf(
        @Composable { modifier: Modifier ->
            val hide = Modifier.toggleable(privacy.isOn, role = Role.Switch, onValueChange = privacy.choose)
            Big(R.drawable.ic_private, stringResource(R.string.tab_private), privacy.isOn, modifier, hide)
        },
        @Composable { modifier: Modifier ->
            val pad = Modifier.toggleable(isPad, role = Role.Switch, onValueChange = choosePad)
            Big(R.drawable.ic_pointer, stringResource(R.string.tab_pad), isPad, modifier, pad)
        }
    )
    Column(Modifier.verticalScroll(rememberScrollState()), Arrangement.spacedBy(10.dp)) {
        for (row in (pages + switches).chunked(columns)) {
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                for (tile in row) tile(Modifier.weight(1f))
                if (row.size < columns) Spacer(Modifier.weight((columns - row.size).toFloat()))
            }
        }
        Text(
            stringResource(R.string.more_text),
            Modifier.widthIn(max = 520.dp).padding(horizontal = 6.dp),
            color = Color.White.copy(alpha = 0.7f),
            style = MaterialTheme.typography.bodySmall
        )
    }
}

@Composable
private fun Big(icon: Int, name: String, isOn: Boolean, modifier: Modifier, act: Modifier) {
    val berry = MaterialTheme.berry
    val ink = if (isOn) berry.onColor else Color.White
    Column(
        modifier.clip(TILE).background(if (isOn) berry.wave else KEY).then(act).heightIn(min = 84.dp)
            .padding(horizontal = 4.dp),
        Arrangement.spacedBy(8.dp, Alignment.CenterVertically),
        Alignment.CenterHorizontally
    ) {
        Icon(painterResource(icon), null, Modifier.size(26.dp), ink)
        Text(name, color = ink, style = MaterialTheme.typography.labelLarge, maxLines = 1)
    }
}

private val TILE = RoundedCornerShape(20.dp)

/** A little lighter than the black around the Mac. The keys on it are lighter again. */
private val GROUND = Color(0xFF15131B)
