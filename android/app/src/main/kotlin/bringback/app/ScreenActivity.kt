package bringback.app

import android.app.NotificationManager
import android.media.projection.MediaProjectionConfig
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.result.contract.ActivityResultContracts.StartActivityForResult

/** Has nothing to see of its own. It lets Android ask whether the Mac may see the screen. */
class ScreenActivity : ComponentActivity() {
    private val asking = registerForActivityResult(StartActivityForResult()) { answer ->
        val yes = answer.data
        if (answer.resultCode == RESULT_OK && yes != null) ScreenService.start(this, yes)
        finish()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        bringback.screenQuestions++
        getSystemService(NotificationManager::class.java).cancel(ConnectionService.SCREEN)
        if (savedInstanceState != null) return
        val manager = getSystemService(MediaProjectionManager::class.java)
        asking.launch(
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                // Otherwise Android suggests to share a single app, and has the person pick one each time.
                manager.createScreenCaptureIntent(MediaProjectionConfig.createConfigForDefaultDisplay())
            } else {
                manager.createScreenCaptureIntent()
            }
        )
    }
}
