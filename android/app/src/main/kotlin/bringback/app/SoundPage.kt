package bringback.app

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.MenuDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp

/** Where the Mac listens and where it plays right now, and how to change that. */
class SoundChoice(val route: SoundRoute, val chooseMicrophone: (Spot) -> Unit, val chooseSpeaker: (Spot) -> Unit) {
    val microphone get() = route.microphone
    val speaker get() = route.speaker
}

@Composable
fun SoundPage(sound: SoundChoice) {
    val headset = sound.route.headset
    Column(Modifier.fillMaxWidth(), Arrangement.spacedBy(14.dp)) {
        Choice(
            R.drawable.ic_volume,
            R.string.sound_speaker,
            when (sound.speaker) {
                Spot.MAC -> R.string.sound_speaker_mac
                Spot.PHONE -> R.string.sound_speaker_phone
                Spot.HEADSET -> R.string.sound_speaker_headset
            },
            sound.speaker,
            headset,
            headset != null,
            sound.chooseSpeaker
        )
        Choice(
            R.drawable.ic_microphone,
            R.string.sound_microphone,
            when (sound.microphone) {
                Spot.MAC -> R.string.sound_microphone_mac
                Spot.PHONE -> R.string.sound_microphone_phone
                Spot.HEADSET if headset?.isWireless == true -> R.string.sound_microphone_wireless
                Spot.HEADSET -> R.string.sound_microphone_headset
            },
            sound.microphone,
            headset,
            headset?.hasMicrophone == true,
            sound.chooseMicrophone
        )
        if (headset == null) Small(R.string.sound_no_headset)
    }
}

/** What is chosen, and a menu with everything that could be. */
@Composable
private fun Choice(
    icon: Int,
    name: Int,
    text: Int,
    now: Spot,
    headset: Headset?,
    hasHeadset: Boolean,
    choose: (Spot) -> Unit
) {
    var isOpen by remember { mutableStateOf(false) }
    val berry = MaterialTheme.berry
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Box {
            Row(
                Modifier.fillMaxWidth().clip(RoundedCornerShape(20.dp)).background(KEY)
                    .clickable(
                        onClickLabel = stringResource(R.string.sound_choose),
                        role = Role.DropdownList
                    ) { isOpen = true }
                    .heightIn(min = 68.dp).padding(horizontal = 14.dp, vertical = 10.dp),
                Arrangement.spacedBy(14.dp),
                Alignment.CenterVertically
            ) {
                val isHere = now != Spot.MAC
                Box(
                    Modifier.size(42.dp).clip(CircleShape).background(if (isHere) berry.wave else GREY),
                    Alignment.Center
                ) {
                    Icon(painterResource(icon), null, Modifier.size(22.dp), if (isHere) berry.onColor else Color.White)
                }
                Column(Modifier.weight(1f)) {
                    Text(
                        stringResource(name),
                        color = Color.White.copy(alpha = 0.7f),
                        style = MaterialTheme.typography.labelMedium
                    )
                    Text(
                        now.words(headset),
                        color = Color.White,
                        style = MaterialTheme.typography.titleMedium,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                }
                Icon(painterResource(R.drawable.ic_down), null, Modifier.size(22.dp), Color.White.copy(alpha = 0.8f))
            }
            DropdownMenu(
                isOpen,
                { isOpen = false },
                Modifier.widthIn(min = 230.dp),
                shape = RoundedCornerShape(20.dp),
                containerColor = GREY
            ) {
                for (spot in Spot.entries) {
                    if (spot == Spot.HEADSET && !hasHeadset) continue
                    val isNow = spot == now
                    DropdownMenuItem(
                        {
                            Text(
                                spot.words(headset),
                                style = MaterialTheme.typography.titleSmall,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis
                            )
                        },
                        {
                            isOpen = false
                            if (!isNow) choose(spot)
                        },
                        Modifier.heightIn(min = 52.dp).semantics { selected = isNow },
                        leadingIcon = { Icon(painterResource(spot.icon()), null, Modifier.size(22.dp)) },
                        trailingIcon = {
                            if (isNow) {
                                Icon(
                                    painterResource(R.drawable.ic_check),
                                    null,
                                    Modifier.size(20.dp),
                                    berry.wave
                                )
                            }
                        },
                        colors = MenuDefaults.itemColors(Color.White, Color.White)
                    )
                }
            }
        }
        Small(text)
    }
}

@Composable
private fun Small(text: Int) = Text(
    stringResource(text),
    Modifier.padding(horizontal = 6.dp),
    color = Color.White.copy(alpha = 0.7f),
    style = MaterialTheme.typography.bodySmall
)

private fun Spot.icon() = when (this) {
    Spot.MAC -> R.drawable.ic_laptop
    Spot.PHONE -> R.drawable.ic_phone
    Spot.HEADSET -> R.drawable.ic_earphones
}

@Composable
private fun Spot.words(headset: Headset?) = when (this) {
    Spot.MAC -> stringResource(R.string.sound_mac)
    Spot.PHONE -> stringResource(R.string.sound_phone)
    Spot.HEADSET -> headset?.name ?: stringResource(R.string.sound_headset)
}

private val GREY = Color(0xFF383544)
