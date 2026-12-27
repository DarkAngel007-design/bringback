package bringback.app

import android.annotation.SuppressLint
import android.app.PendingIntent
import android.app.StatusBarManager
import android.content.ClipboardManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.drawable.Icon
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import androidx.activity.ComponentActivity
import androidx.annotation.RequiresApi

/** "Send copied" in the quick settings, next to Wi-Fi and Bluetooth. */
class CopyTile : TileService() {
    override fun onStartListening() {
        qsTile?.run {
            state = Tile.STATE_INACTIVE
            updateTile()
        }
    }

    override fun onClick() {
        val intent = Intent(this, CopyActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startActivityAndCollapse(PendingIntent.getActivity(this, 0, intent, PendingIntent.FLAG_IMMUTABLE))
        } else {
            openOnOlder(intent)
        }
    }

    @SuppressLint("StartActivityAndCollapseDeprecated")
    @Suppress("DEPRECATION")
    private fun openOnOlder(intent: Intent) = startActivityAndCollapse(intent)

    companion object {
        /** Android asks the person whether to add it. */
        @RequiresApi(Build.VERSION_CODES.TIRAMISU)
        fun offer(context: Context) = context.getSystemService(StatusBarManager::class.java).requestAddTileService(
            ComponentName(context, CopyTile::class.java),
            context.getString(R.string.send_copied),
            Icon.createWithResource(context, R.drawable.ic_copied),
            context.mainExecutor
        ) { }
    }
}

/**
 * Shows nothing. Android lets an app read the clipboard only while it is in front, so this comes to
 * the front for a moment.
 */
class CopyActivity : ComponentActivity() {
    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (!hasFocus || isFinishing) return
        bringback.sendCopied(SharedFiles.copied(getSystemService(ClipboardManager::class.java).primaryClip))
        finish()
    }
}
