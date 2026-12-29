package bringback.app

import android.app.UiModeManager
import android.content.Context
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.core.content.edit
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** Whether the app is light or dark. [word] is how it is saved, so it must stay the same. */
enum class Shade(val word: String, val title: Int, val icon: Int, val mode: Int) {
    /** For Android, "auto" means that this app has no wish of its own. */
    SYSTEM("system", R.string.shade_system, R.drawable.ic_system, UiModeManager.MODE_NIGHT_AUTO),
    LIGHT("light", R.string.shade_light, R.drawable.ic_light, UiModeManager.MODE_NIGHT_NO),
    DARK("dark", R.string.shade_dark, R.drawable.ic_dark, UiModeManager.MODE_NIGHT_YES);

    companion object {
        fun of(word: String?): Shade = entries.find { it.word == word } ?: SYSTEM
    }
}

/**
 * What the person has chosen. Android itself applies it to every screen, also to the empty one that it shows while
 * the app starts. It does not say what it applies, so we remember that here.
 */
class ShadeChoice(context: Context) {
    private val saved = context.getSharedPreferences("shade", Context.MODE_PRIVATE)
    private val screens = context.getSystemService(UiModeManager::class.java)
    private val mutableNow = MutableStateFlow(Shade.of(saved.getString(KEY, null)))
    val now: StateFlow<Shade> = mutableNow.asStateFlow()

    fun choose(shade: Shade) {
        saved.edit { putString(KEY, shade.word) }
        mutableNow.value = shade
        apply()
    }

    /** When the app starts, in case Android and we remember different things. Otherwise it changes nothing. */
    fun apply() = screens.setApplicationNightMode(now.value.mode)

    private companion object {
        const val KEY = "shade"
    }
}

/** A round button with a menu behind it. */
@Composable
fun ShadeButton(modifier: Modifier = Modifier) {
    val choice = LocalContext.current.bringback.shade
    val now by choice.now.collectAsStateWithLifecycle()
    var isOpen by remember { mutableStateOf(false) }
    val colors = MaterialTheme.colorScheme
    Box(modifier) {
        Panel(Modifier.size(48.dp), CircleShape, { isOpen = true }) {
            Box(contentAlignment = Alignment.Center) {
                Icon(
                    painterResource(now.icon),
                    stringResource(R.string.shade, stringResource(now.title)),
                    Modifier.size(22.dp)
                )
            }
        }
        DropdownMenu(
            isOpen,
            { isOpen = false },
            Modifier.widthIn(min = 210.dp),
            shape = RoundedCornerShape(20.dp),
            containerColor = colors.surfaceContainer
        ) {
            for (shade in Shade.entries) {
                val isNow = shade == now
                DropdownMenuItem(
                    { Text(stringResource(shade.title), style = MaterialTheme.typography.titleSmall) },
                    {
                        isOpen = false
                        if (!isNow) choice.choose(shade)
                    },
                    Modifier.heightIn(min = 52.dp).semantics { selected = isNow },
                    leadingIcon = { Icon(painterResource(shade.icon), null, Modifier.size(22.dp)) },
                    trailingIcon = {
                        if (isNow) {
                            Icon(
                                painterResource(R.drawable.ic_check),
                                null,
                                Modifier.size(20.dp),
                                MaterialTheme.berry.ring
                            )
                        }
                    }
                )
            }
        }
    }
}
