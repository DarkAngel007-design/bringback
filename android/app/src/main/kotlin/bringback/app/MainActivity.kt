package bringback.app

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.viewModels
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import bringback.app.PairingModel.Screen

class MainActivity : ComponentActivity() {
    private val model: PairingModel by viewModels {
        viewModelFactory { initializer { PairingModel(RealPairingWorld(applicationContext)) } }
    }
    private var isCameraAllowed by mutableStateOf(false)

    private val permissions = registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
        isCameraAllowed = isAllowed(Manifest.permission.CAMERA)
        if (localNetwork.all(::isAllowed)) model.scan() else model.localNetworkDenied()
    }

    /** Android 17 asks the person before an app may reach the Mac. Earlier versions just allow it. */
    private val localNetwork =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.CINNAMON_BUN) {
            listOf(Manifest.permission.ACCESS_LOCAL_NETWORK)
        } else {
            emptyList()
        }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        val actions = PairingActions(
            scan = { permissions.launch((localNetwork + Manifest.permission.CAMERA).toTypedArray()) },
            scanned = model::scanned,
            back = model::back,
            unpair = model::unpair,
            openSettings = ::openSettings
        )
        setContent {
            val context = LocalContext.current
            val colors =
                if (isSystemInDarkTheme()) dynamicDarkColorScheme(context) else dynamicLightColorScheme(context)
            MaterialTheme(colorScheme = colors) {
                val screen by model.screen.collectAsStateWithLifecycle()
                BackHandler(enabled = screen != Screen.Welcome && screen != Screen.Paired) { model.back() }
                PairingScreen(screen, isCameraAllowed, actions)
            }
        }
    }

    /**
     * Lets a test stand in for the camera, only in a debug build:
     * `adb shell am start -n <app>/bringback.app.MainActivity --es qr '<text of the code>'`
     */
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (BuildConfig.DEBUG) intent.getStringExtra("qr")?.let(model::scanned)
    }

    override fun onResume() {
        super.onResume()
        // The person may come back from Settings.
        isCameraAllowed = isAllowed(Manifest.permission.CAMERA)
    }

    private fun isAllowed(permission: String) = checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED

    private fun openSettings() =
        startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null)))
}
