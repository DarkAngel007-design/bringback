package bringback.app

import android.graphics.BitmapFactory
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import bringback.link.Desk

/** What the page needs to know of the Mac. Null if the Mac does not answer. */
interface DeskTools {
    suspend fun apps(): List<Desk.App>?

    suspend fun menus(): Desk.Menus?

    fun open(app: Desk.App)

    fun choose(item: Desk.Item)

    /** Lets the Mac send a picture of [area], or of all of that [display]. */
    fun snip(display: Int, area: Desk.Area?)
}

private sealed interface Loaded<out T> {
    data object Loading : Loaded<Nothing>

    data class There<T>(val value: T) : Loaded<T>

    data object Failed : Loaded<Nothing>
}

/** Asks the Mac each time that this is opened, because everything there may have changed. */
@Composable
private fun <T : Any> loaded(load: suspend () -> T?) = produceState<Loaded<T>>(Loaded.Loading) {
    value = load()?.let { Loaded.There(it) } ?: Loaded.Failed
}

@Composable
private fun NotThere(state: Loaded<*>) {
    Box(Modifier.fillMaxWidth().heightIn(min = 160.dp), Alignment.Center) {
        if (state is Loaded.Loading) {
            CircularProgressIndicator(Modifier.size(36.dp), MaterialTheme.berry.wave)
        } else {
            Text(
                stringResource(R.string.desk_failed),
                color = Color.White,
                textAlign = TextAlign.Center,
                style = MaterialTheme.typography.bodyLarge
            )
        }
    }
}

/** The open apps as large as on a phone. A tap brings one to the front. */
@Composable
fun OpenApps(tools: DeskTools, chosen: () -> Unit) {
    val state by loaded(tools::apps)
    val apps = (state as? Loaded.There)?.value ?: return NotThere(state)
    val feel = LocalHapticFeedback.current
    val shape = RoundedCornerShape(18.dp)
    LazyVerticalGrid(GridCells.Adaptive(82.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        items(apps, { it.id }) { app ->
            Column(
                Modifier.clip(shape).background(if (app.isFront) KEY else Color.Transparent)
                    .clickable(role = Role.Button) {
                        feel.performHapticFeedback(HapticFeedbackType.Confirm)
                        tools.open(app)
                        chosen()
                    }
                    .semantics { selected = app.isFront }
                    .padding(vertical = 10.dp, horizontal = 4.dp),
                Arrangement.spacedBy(4.dp),
                Alignment.CenterHorizontally
            ) {
                AppIcon(app)
                Text(
                    app.name,
                    color = Color.White,
                    style = MaterialTheme.typography.labelMedium,
                    textAlign = TextAlign.Center,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
            }
        }
    }
}

@Composable
private fun AppIcon(app: Desk.App) {
    val picture = remember(app) { app.icon?.let { BitmapFactory.decodeByteArray(it, 0, it.size) }?.asImageBitmap() }
    if (picture != null) {
        Image(picture, null, Modifier.size(56.dp))
    } else {
        Box(Modifier.size(56.dp).background(KEY, RoundedCornerShape(16.dp)), Alignment.Center) {
            Icon(painterResource(R.drawable.ic_laptop), null, Modifier.size(28.dp), Color.White)
        }
    }
}

/** The menus of the app in front, as lists with rows that a thumb can hit. */
@Composable
fun AppMenus(tools: DeskTools, chosen: () -> Unit) {
    val state by loaded(tools::menus)
    val menus = (state as? Loaded.There)?.value ?: return NotThere(state)
    if (menus.items.isEmpty()) return NotThere(Loaded.Failed)
    // The first menu is the one with the name of the app. What people look for starts with the second.
    var menu by remember(menus) { mutableStateOf(menus.items.getOrElse(1) { menus.items.first() }) }
    var inside by remember(menu) { mutableStateOf<Desk.Item?>(null) }
    BackHandler(inside != null) { inside = null }
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(Modifier.horizontalScroll(rememberScrollState()), Arrangement.spacedBy(8.dp)) {
            for (each in menus.items) Cap(each.title, isOn = each == menu) { menu = each }
        }
        val now = inside
        LazyColumn {
            if (now != null) {
                item(now.path) { Entry(now.copy(isEnabled = true, isChecked = false), isBack = true) { inside = null } }
            }
            items((now ?: menu).items.orEmpty(), { it.path }) { entry ->
                Entry(entry) {
                    if (entry.items != null) {
                        inside = entry
                    } else {
                        tools.choose(entry)
                        chosen()
                    }
                }
            }
        }
    }
}

@Composable
private fun Entry(item: Desk.Item, isBack: Boolean = false, onClick: () -> Unit) {
    val feel = LocalHapticFeedback.current
    val ink = Color.White.copy(alpha = if (item.isEnabled) 1f else 0.38f)
    Row(
        Modifier.fillMaxWidth().heightIn(min = 52.dp).clip(RoundedCornerShape(12.dp))
            .clickable(item.isEnabled, role = Role.Button) {
                feel.performHapticFeedback(HapticFeedbackType.VirtualKey)
                onClick()
            }
            .padding(horizontal = 12.dp),
        Arrangement.spacedBy(10.dp),
        Alignment.CenterVertically
    ) {
        if (isBack) Icon(painterResource(R.drawable.ic_back), stringResource(R.string.back), Modifier.size(20.dp), ink)
        if (item.isChecked) Text("✓", color = MaterialTheme.berry.wave, style = MaterialTheme.typography.titleMedium)
        Text(
            item.title,
            Modifier.weight(1f).padding(vertical = 8.dp),
            color = ink,
            style = MaterialTheme.typography.bodyLarge,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis
        )
        item.keys?.let {
            // The letters of this app do not have all signs, and what stands in for them is too small.
            Text(
                it,
                color = ink.copy(alpha = ink.alpha * 0.75f),
                fontFamily = FontFamily.SansSerif,
                style = MaterialTheme.typography.titleMedium
            )
        }
        if (item.items != null && !isBack) {
            Icon(painterResource(R.drawable.ic_forward), null, Modifier.size(18.dp), ink)
        }
    }
}
