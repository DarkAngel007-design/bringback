package bringback.app

import android.content.Intent
import android.os.Bundle
import android.provider.Settings
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp

/** Explains the permission for the Mac's mouse and keyboard before Android's own settings do. */
class TouchActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        bringback.openings++
        enableEdgeToEdge()
        setContent {
            BringbackTheme {
                // Gives the words their colour, in the dark as well.
                Surface(color = MaterialTheme.colorScheme.background) {
                    if (BuildConfig.HAS_TOUCH) {
                        Explanation(R.string.touch_text, R.string.touch_open, {
                            startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
                            finish()
                        }, ::finish)
                    } else {
                        Explanation(R.string.touch_left_out, R.string.done, ::finish)
                    }
                }
            }
        }
    }
}

@Composable
private fun Explanation(text: Int, button: Int, press: () -> Unit, close: (() -> Unit)? = null) {
    Stage(
        above = {
            Text(
                stringResource(R.string.touch_title),
                Modifier.padding(top = 12.dp).semantics { heading() },
                style = MaterialTheme.typography.headlineLarge
            )
        },
        below = {
            Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                Text(
                    stringResource(text, stringResource(R.string.app_name)),
                    style = MaterialTheme.typography.bodyLarge
                )
                BigButton(stringResource(button), press)
                if (close != null) QuietButton(stringResource(R.string.touch_no), close)
            }
        }
    ) {
        WaveButton(stringResource(button), 180.dp, press) {
            Icon(painterResource(R.drawable.ic_pointer), null, Modifier.size(84.dp), MaterialTheme.berry.onColor)
        }
    }
}
