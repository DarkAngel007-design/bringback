package bringback.app

import android.media.MediaCodec
import android.media.MediaCodecList
import android.media.MediaFormat
import android.util.Log
import android.view.Surface
import bringback.link.ScreenLine.Kind
import java.nio.ByteBuffer
import kotlin.concurrent.thread

/**
 * Draws the Mac's H.264 on [surface], each picture as soon as it is there. Everything is called from
 * the one thread that reads from the Mac.
 *
 * A phone has more than one decoder, and the best one does not work on every phone. So if one fails
 * before anything was drawn, the next one gets everything from the start.
 */
class MacPicture(
    private val surface: Surface,
    private val width: Int,
    private val height: Int,
    /** Called from another thread, once it is known how large the pictures really are. */
    private val sized: (Int, Int) -> Unit = { _, _ -> }
) : AutoCloseable {
    private val decoders = ArrayDeque(
        MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos
            .filter { !it.isEncoder && MediaFormat.MIMETYPE_VIDEO_AVC in it.supportedTypes }
            .map { it.name }
    )
    private var setup: ByteArray? = null
    private var decoder: Decoder? = null

    /** Everything since the last whole picture, until something was drawn. */
    private val undrawn = mutableListOf<ByteArray>()

    fun take(kind: Kind, content: ByteArray) {
        when (kind) {
            Kind.ALIVE, Kind.SOUND -> Unit
            // The same settings come again with every whole picture. That is no reason to start anew.
            Kind.SETUP -> setup = setup ?: content
            Kind.KEY, Kind.PICTURE -> {
                if (kind == Kind.KEY) undrawn.clear()
                if (decoder?.hasDrawn != true) undrawn += content
                draw(content)
            }
        }
    }

    private fun draw(content: ByteArray) {
        val setup = setup ?: return
        try {
            val decoder = decoder ?: return start(setup)
            decoder.draw(content)
            if (decoder.hasDrawn) undrawn.clear()
        } catch (error: RuntimeException) {
            // Which kind of error it is depends on the phone.
            if (decoder?.hasDrawn == true || decoders.isEmpty()) throw error
            Log.w(TAG, "This decoder does not work, so try the next one", error)
            decoder?.close()
            decoder = null
            draw(content)
        }
    }

    private fun start(setup: ByteArray) {
        val name = decoders.removeFirstOrNull() ?: error("No decoder is left")
        val format = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, width, height).apply {
            setByteBuffer("csd-0", ByteBuffer.wrap(setup))
            setInteger(MediaFormat.KEY_PRIORITY, 0)
            setInteger(MediaFormat.KEY_LOW_LATENCY, 1)
        }
        Decoder(name, format, surface, sized).also { decoder = it }.run { undrawn.forEach(::draw) }
    }

    override fun close() {
        decoder?.close()
        decoder = null
    }

    private class Decoder(name: String, format: MediaFormat, surface: Surface, private val sized: (Int, Int) -> Unit) :
        AutoCloseable {
        private val codec = MediaCodec.createByCodecName(name)

        @Volatile
        private var isClosed = false

        @Volatile
        var hasDrawn = false
            private set

        // On its own, so that a picture does not wait for the next one from the Mac.
        private val drawing = thread(start = false, name = "mac-picture") {
            val info = MediaCodec.BufferInfo()
            try {
                while (!isClosed) {
                    val index = codec.dequeueOutputBuffer(info, 50_000)
                    if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) tell(codec.outputFormat)
                    if (index < 0) continue
                    codec.releaseOutputBuffer(index, true)
                    hasDrawn = true
                }
            } catch (error: IllegalStateException) {
                // The next picture meets the same error, and is in a better place to deal with it.
                if (!isClosed) Log.w(TAG, "The decoder stopped", error)
            }
        }

        init {
            try {
                codec.configure(format, surface, null, 0)
                codec.start()
            } catch (error: RuntimeException) {
                codec.release()
                throw error
            }
            drawing.start()
        }

        /** Decoders work with whole blocks, so the picture may be a little smaller than their buffer. */
        private fun tell(format: MediaFormat) {
            val right = format.getInteger("crop-right", format.getInteger(MediaFormat.KEY_WIDTH) - 1)
            val bottom = format.getInteger("crop-bottom", format.getInteger(MediaFormat.KEY_HEIGHT) - 1)
            sized(right + 1 - format.getInteger("crop-left", 0), bottom + 1 - format.getInteger("crop-top", 0))
        }

        fun draw(content: ByteArray) {
            val index = codec.dequeueInputBuffer(500_000)
            // Every picture builds on the one before, so this one cannot just be left out.
            check(index >= 0) { "The decoder does not keep up" }
            codec.getInputBuffer(index)?.put(content)
            codec.queueInputBuffer(index, 0, content.size, System.nanoTime() / 1000, 0)
        }

        override fun close() {
            isClosed = true
            drawing.join()
            codec.release()
        }
    }

    companion object {
        private const val TAG = "Display"
    }
}
