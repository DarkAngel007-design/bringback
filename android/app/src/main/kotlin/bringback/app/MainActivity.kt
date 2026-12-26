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
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import bringback.app.PairingModel.Screen
import bringback.link.MacAddress

class MainActivity : ComponentActivity() {
    private val model: PairingModel by viewModels {
        viewModelFactory { initializer { PairingModel(RealPairingWorld(applicationContext)) } }
    }
    private var isCameraAllowed by mutableStateOf(false)

    private val permissions = registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
        isCameraAllowed = isAllowed(Manifest.permission.CAMERA)
        if (localNetwork.all(::isAllowed)) model.scan() else model.localNetworkDenied()
    }

    private val picker = registerForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris ->
        if (uris.isNotEmpty()) bringback.send(uris)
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
            openSettings = ::openSettings,
            pickFiles = { picker.launch(arrayOf("*/*")) }
        )
        setContent {
            BringbackTheme {
                val screen by model.screen.collectAsStateWithLifecycle()
                BackHandler(enabled = screen != Screen.Welcome && screen != Screen.Paired) { model.back() }
                val files by bringback.queue.files.collectAsStateWithLifecycle()
                PairingScreen(screen, files, isCameraAllowed, actions)
            }
        }
    }

    /**
     * Lets a test stand in for the camera and for finding the Mac, only in a debug build:
     * `adb shell am start -n <app>/bringback.app.MainActivity --es qr '<text of the code>' --es mac <host:port>`
     */
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (!BuildConfig.DEBUG) return
        intent.getStringExtra("qr")?.let(model::scanned)
        intent.getStringExtra("mac")?.let {
            MacFinder.debugAddress = MacAddress(it.substringBefore(':'), it.substringAfter(':').toInt())
        }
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
