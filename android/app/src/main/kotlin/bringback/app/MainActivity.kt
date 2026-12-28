package bringback.app

import android.Manifest
import android.app.NotificationManager
import android.content.ActivityNotFoundException
import android.content.ClipboardManager
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.result.contract.ActivityResultContracts.PickVisualMedia
import androidx.activity.viewModels
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.edit
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import bringback.app.PairingModel.Screen
import bringback.link.MacAddress
import java.io.IOException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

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
        if (uris.isNotEmpty()) bringback.picked = uris
    }

    private val photoPicker =
        registerForActivityResult(ActivityResultContracts.PickMultipleVisualMedia()) { uris ->
            if (uris.isNotEmpty()) bringback.picked = uris
        }

    private val notifications = registerForActivityResult(ActivityResultContracts.RequestPermission()) {
        // Files arrive without it. The person then only does not hear about them.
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
        if (savedInstanceState == null && intent.action == REMOTE) bringback.wantsRemote = true
        val actions = PairingActions(
            scan = { permissions.launch((localNetwork + Manifest.permission.CAMERA).toTypedArray()) },
            scanned = model::scanned,
            back = model::back,
            unpair = model::unpair,
            joined = ::askForNotifications,
            open = ::open,
            openSettings = ::openSettings,
            pickFiles = { picker.launch(arrayOf("*/*")) },
            pickPhotos = { photoPicker.launch(PickVisualMediaRequest(PickVisualMedia.ImageAndVideo)) },
            sendCopied = ::sendCopied
        )
        setContent {
            BringbackTheme {
                val screen by model.screen.collectAsStateWithLifecycle()
                BackHandler(enabled = screen !in setOf(Screen.Welcome, Screen.Left, Screen.Paired)) { model.back() }
                val files by bringback.queue.files.collectAsStateWithLifecycle()
                val arrived by bringback.arrivals.files.collectAsStateWithLifecycle()
                PairingScreen(screen, Transfers(files, arrived), isCameraAllowed, actions)
            }
        }
    }

    /**
     * Lets a test stand in for the camera and for finding the Mac, only in a debug build:
     * `adb shell am start -n <app>/bringback.app.MainActivity --es qr '<text of the code>' --es mac <host:port>`
     */
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (intent.action == REMOTE) bringback.wantsRemote = true
        if (!BuildConfig.DEBUG) return
        intent.getStringExtra("qr")?.let(model::scanned)
        intent.getStringExtra("mac")?.let {
            MacFinder.debugAddress =
                if (it == "none") {
                    MacFinder.nowhere
                } else {
                    MacAddress(it.substringBefore(':'), it.substringAfter(':').toInt())
                }
            bringback.connection?.nudge()
        }
    }

    override fun onResume() {
        super.onResume()
        lifecycleScope.launch(Dispatchers.IO) {
            val isPaired = try {
                bringback.pairedMac.load() != null
            } catch (_: IOException) {
                // The screen already says that something is wrong with it.
                false
            }
            if (isPaired) ConnectionService.start(this@MainActivity)
        }
        getSystemService(NotificationManager::class.java).cancel(ConnectionService.JOB)
        // The person may come back from Settings.
        isCameraAllowed = isAllowed(Manifest.permission.CAMERA)
    }

    private fun isAllowed(permission: String) = checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED

    /** Reads what was copied only now, when the person asks for it. Android shows that it was read. */
    private fun sendCopied() {
        val clipboard = getSystemService(ClipboardManager::class.java)
        bringback.sendCopied(SharedFiles.copied(clipboard.primaryClip), ::offerTile)
    }

    /** Once, right after it was useful for the first time. */
    private fun offerTile() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        val offers = getSharedPreferences("offers", MODE_PRIVATE)
        if (offers.getBoolean("tile", false)) return
        offers.edit { putBoolean("tile", true) }
        CopyTile.offer(this)
    }

    private fun askForNotifications() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            notifications.launch(Manifest.permission.POST_NOTIFICATIONS)
        }
    }

    private fun open(file: Arrived) {
        lifecycleScope.launch {
            val problem = when {
                !withContext(Dispatchers.IO) { isThere(file) } -> R.string.gone
                !show(file) -> R.string.no_app
                else -> return@launch
            }
            Toast.makeText(this@MainActivity, problem, Toast.LENGTH_LONG).show()
        }
    }

    /** The person may have deleted or moved it since it came. */
    private fun isThere(file: Arrived): Boolean = try {
        file.uri?.let { contentResolver.openFileDescriptor(it, "r")?.use { true } } ?: false
    } catch (_: Exception) {
        // It may be on a memory card that is gone, or belong to an app that is.
        false
    }

    private fun show(file: Arrived): Boolean = try {
        startActivity(file.viewing())
        true
    } catch (_: ActivityNotFoundException) {
        false
    }

    private fun openSettings() =
        startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null)))

    companion object {
        /** Opens the app at the remote. */
        const val REMOTE = "bringback.REMOTE"
    }
}
