package bringback.app

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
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
import androidx.compose.ui.unit.dp

/** Where the Mac listens and where it plays. True is this phone. */
class SoundChoice(
    val isMicrophone: Boolean,
    val isSpeaker: Boolean,
    val chooseMicrophone: (Boolean) -> Unit,
    val chooseSpeaker: (Boolean) -> Unit
)

@Composable
fun SoundPage(sound: SoundChoice) {
    Column(Modifier.fillMaxWidth(), Arrangement.spacedBy(18.dp)) {
        Choice(
            R.drawable.ic_microphone,
            R.string.sound_microphone,
            if (sound.isMicrophone) R.string.sound_microphone_phone else R.string.sound_microphone_mac,
            sound.isMicrophone,
            sound.chooseMicrophone
        )
        Choice(
            R.drawable.ic_volume,
            R.string.sound_speaker,
            if (sound.isSpeaker) R.string.sound_speaker_phone else R.string.sound_speaker_mac,
            sound.isSpeaker,
            sound.chooseSpeaker
        )
    }
}

@Composable
private fun Choice(icon: Int, name: Int, text: Int, isPhone: Boolean, choose: (Boolean) -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(painterResource(icon), null, Modifier.size(20.dp), Color.White)
            Text(stringResource(name), color = Color.White, style = MaterialTheme.typography.titleMedium)
        }
        Row(Modifier.fillMaxWidth().clip(CircleShape).background(KEY).padding(4.dp).selectableGroup()) {
            Side(R.string.sound_mac, !isPhone, Modifier.weight(1f)) { choose(false) }
            Side(R.string.sound_phone, isPhone, Modifier.weight(1f)) { choose(true) }
        }
        Text(
            stringResource(text),
            color = Color.White.copy(alpha = 0.7f),
            style = MaterialTheme.typography.bodySmall
        )
    }
}

@Composable
private fun Side(name: Int, isOn: Boolean, modifier: Modifier, onClick: () -> Unit) {
    val berry = MaterialTheme.berry
    Box(
        modifier.heightIn(min = 48.dp).clip(CircleShape).background(if (isOn) berry.wave else Color.Transparent)
            .selectable(isOn, role = Role.RadioButton, onClick = onClick),
        Alignment.Center
    ) {
        Text(
            stringResource(name),
            color = if (isOn) berry.onColor else Color.White,
            style = MaterialTheme.typography.labelLarge
        )
    }
}
