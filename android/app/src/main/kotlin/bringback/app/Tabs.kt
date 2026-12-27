package bringback.app

import androidx.compose.animation.animateColorAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Badge
import androidx.compose.material3.BadgedBox
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp

/** The parts of the app that the bar at the bottom leads to. */
enum class Tab(val title: Int, val icon: Int) {
    SEND(R.string.tab_send, R.drawable.ic_send),
    REMOTE(R.string.tab_remote, R.drawable.ic_remote),
    HISTORY(R.string.history, R.drawable.ic_history)
}

/** [content] above the bar, on the same ground. With [isRemoteWaiting], a dot says that the Mac needs an answer. */
@Composable
fun WithTabs(now: Tab, isRemoteWaiting: Boolean, open: (Tab) -> Unit, content: @Composable () -> Unit) {
    Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Box(Modifier.weight(1f).consumeWindowInsets(WindowInsets.navigationBars)) { content() }
            Panel(
                Modifier.navigationBarsPadding().padding(horizontal = 20.dp, vertical = 10.dp).widthIn(max = 420.dp),
                CircleShape
            ) {
                Row(Modifier.fillMaxWidth().padding(5.dp).selectableGroup(), Arrangement.spacedBy(4.dp)) {
                    for (tab in Tab.entries) {
                        val isWaiting = tab == Tab.REMOTE && isRemoteWaiting
                        One(tab, tab == now, isWaiting, Modifier.weight(1f)) { open(tab) }
                    }
                }
            }
        }
    }
}

@Composable
private fun One(tab: Tab, isHere: Boolean, isWaiting: Boolean, modifier: Modifier, open: () -> Unit) {
    val berry = MaterialTheme.berry
    val ground by animateColorAsState(if (isHere) berry.wave else Color.Transparent, label = "ground")
    val ink by animateColorAsState(
        if (isHere) berry.onColor else MaterialTheme.colorScheme.onSurfaceVariant,
        label = "ink"
    )
    Surface(modifier.clip(CircleShape).selectable(isHere, role = Role.Tab, onClick = open), CircleShape, ground, ink) {
        Column(Modifier.padding(vertical = 7.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            BadgedBox({ if (isWaiting) Badge(containerColor = MaterialTheme.colorScheme.error) }) {
                val name = if (isWaiting) stringResource(R.string.job_waits) else null
                Icon(painterResource(tab.icon), name, Modifier.size(24.dp))
            }
            Text(stringResource(tab.title), style = MaterialTheme.typography.labelMedium, maxLines = 1)
        }
    }
}
