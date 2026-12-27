package bringback.app

import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.media.projection.MediaProjection
import android.util.Size
import android.view.Surface
import bringback.link.ScreenLine
import bringback.link.ScreenLine.Kind
import java.nio.ByteBuffer
import kotlin.math.max
import kotlin.math.min

/** How good the picture is. On the way over the internet, less is smoother. */
data class ScreenQuality(val longest: Int, val bits: Int, val pictures: Int) {
    companion object {
        val near = ScreenQuality(1920, 8_000_000, 60)
        val far = ScreenQuality(1280, 2_500_000, 30)
    }
}

/** As large as [quality] allows, in the shape of [screen]. Encoders want multiples of eight. */
fun pictureSize(screen: Size, quality: ScreenQuality): Size {
    val scale = min(1f, quality.longest.toFloat() / max(screen.width, screen.height))
    fun side(length: Int) = max(8, (length * scale / 8).toInt() * 8)
    return Size(side(screen.width), side(screen.height))
}

/** Turns what [projection] sees into H.264, picture by picture, until [stop]. */
class ScreenCapture(
    private val projection: MediaProjection,
    screen: Size,
    private val density: Int,
    private val quality: ScreenQuality
) {
    /** The screen as it is now. Set it when the phone was turned. */
    @Volatile
    var screen: Size = screen

    @Volatile
    private var isStopped = false
    private var display: VirtualDisplay? = null

    fun stop() {
        isStopped = true
    }

    /** Blocks until [stop], or until [parts] cannot be sent any more. */
    fun run(parts: ScreenLine.Parts) {
        try {
            while (!isStopped) {
                val now = screen
                encode(now, parts) { !isStopped && screen == now }
            }
        } finally {
            display?.release()
            display = null
        }
    }

    private fun encode(screen: Size, parts: ScreenLine.Parts, goesOn: () -> Boolean) {
        val size = pictureSize(screen, quality)
        val codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
        var surface: Surface? = null
        try {
            codec.configure(format(size), null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            surface = codec.createInputSurface()
            codec.start()
            show(size, surface)
            drain(codec, parts, goesOn)
            display?.surface = null
            codec.stop()
        } finally {
            codec.release()
            surface?.release()
        }
    }

    /** Android allows only one display for each yes, so the same one gets another size. */
    private fun show(size: Size, surface: Surface) {
        val display = display
        if (display == null) {
            this.display = projection.createVirtualDisplay(
                "Mac",
                size.width,
                size.height,
                density,
                DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR,
                surface,
                null,
                null
            )
        } else {
            display.resize(size.width, size.height, density)
            display.surface = surface
        }
    }

    private fun format(size: Size) =
        MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, size.width, size.height).apply {
            setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
            setInteger(MediaFormat.KEY_BIT_RATE, quality.bits)
            setInteger(MediaFormat.KEY_FRAME_RATE, quality.pictures)
            setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 5)
            setFloat(MediaFormat.KEY_MAX_FPS_TO_ENCODER, quality.pictures.toFloat())
            // A still screen gets sharp, because the encoder sees it a few times more.
            setLong(MediaFormat.KEY_REPEAT_PREVIOUS_FRAME_AFTER, 250_000)
            // Each picture at once, and never one that needs a later one.
            setInteger(MediaFormat.KEY_MAX_B_FRAMES, 0)
            setInteger(MediaFormat.KEY_LATENCY, 1)
            setInteger(MediaFormat.KEY_PRIORITY, 0)
        }

    private fun drain(codec: MediaCodec, parts: ScreenLine.Parts, goesOn: () -> Boolean) {
        val info = MediaCodec.BufferInfo()
        while (goesOn()) {
            val index = codec.dequeueOutputBuffer(info, 500_000)
            if (index == MediaCodec.INFO_TRY_AGAIN_LATER) parts.send(Kind.ALIVE, ByteBuffer.allocate(0))
            if (index < 0) continue
            val content = codec.getOutputBuffer(index)
            if (content != null && info.size > 0) {
                content.position(info.offset).limit(info.offset + info.size)
                parts.send(info.kind(), content)
            }
            codec.releaseOutputBuffer(index, false)
        }
    }

    private fun MediaCodec.BufferInfo.kind() = when {
        flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0 -> Kind.SETUP
        flags and MediaCodec.BUFFER_FLAG_KEY_FRAME != 0 -> Kind.KEY
        else -> Kind.PICTURE
    }
}
