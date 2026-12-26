package bringback.app

import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.core.Preview
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.core.resolutionselector.ResolutionStrategy
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.lifecycle.awaitInstance
import androidx.camera.view.PreviewView
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.google.zxing.BinaryBitmap
import com.google.zxing.PlanarYUVLuminanceSource
import com.google.zxing.ReaderException
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.qrcode.QRCodeReader
import java.util.concurrent.Executors
import kotlinx.coroutines.awaitCancellation

/** The camera picture. Calls [onCode] on the main thread with the text of each QR code it sees. */
@Composable
fun CodeScanner(onCode: (String) -> Unit, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val owner = LocalLifecycleOwner.current
    val view = remember { PreviewView(context).apply { scaleType = PreviewView.ScaleType.FILL_CENTER } }
    val currentOnCode by rememberUpdatedState(onCode)

    LaunchedEffect(owner) {
        val worker = Executors.newSingleThreadExecutor()
        val cameras = ProcessCameraProvider.awaitInstance(context)
        val preview = Preview.Builder().build().apply { surfaceProvider = view.surfaceProvider }
        val analysis = ImageAnalysis.Builder().setResolutionSelector(sharpEnough).build()
        analysis.setAnalyzer(worker) { image ->
            val text = image.use(::readCode) ?: return@setAnalyzer
            view.post { currentOnCode(text) }
        }
        try {
            val camera = if (cameras.hasCamera(CameraSelector.DEFAULT_BACK_CAMERA)) {
                CameraSelector.DEFAULT_BACK_CAMERA
            } else {
                CameraSelector.DEFAULT_FRONT_CAMERA
            }
            cameras.bindToLifecycle(owner, camera, preview, analysis)
            awaitCancellation()
        } finally {
            cameras.unbind(preview, analysis)
            worker.shutdown()
        }
    }
    AndroidView(factory = { view }, modifier = modifier)
}

/** The default is too coarse for a code that fills only part of the picture. */
private val sharpEnough: ResolutionSelector = ResolutionSelector.Builder()
    .setResolutionStrategy(
        ResolutionStrategy(
            android.util.Size(1280, 720),
            ResolutionStrategy.FALLBACK_RULE_CLOSEST_HIGHER_THEN_LOWER
        )
    )
    .build()

/** Reads the brightness of the picture, which is all that a QR code needs. */
private fun readCode(image: ImageProxy): String? {
    val brightness = image.planes[0]
    val bytes = ByteArray(brightness.buffer.remaining()).also { brightness.buffer.get(it) }
    return decodeCode(bytes, brightness.rowStride, image.width, image.height)
}

/** [bytes] has one byte for each pixel, and rows that are [rowStride] long. */
internal fun decodeCode(bytes: ByteArray, rowStride: Int, width: Int, height: Int): String? {
    // The last row may be cut off after its last pixel.
    val whole = if (bytes.size < rowStride * height) bytes.copyOf(rowStride * height) else bytes
    val source = PlanarYUVLuminanceSource(whole, rowStride, height, 0, 0, width, height, false)
    return try {
        QRCodeReader().decode(BinaryBitmap(HybridBinarizer(source))).text
    } catch (_: ReaderException) {
        null
    }
}
