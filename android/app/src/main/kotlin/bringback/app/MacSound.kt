package bringback.app

import android.annotation.SuppressLint
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.MediaRecorder.AudioSource
import android.util.Log
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import bringback.link.MacAddress
import bringback.link.SoundLine
import bringback.link.SoundLine.End
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/**
 * This phone as the Mac's speaker and microphone, each on its own, while the control is open.
 *
 * [line] makes a new connection. [missing] is called when the Mac cannot hear this phone yet.
 */
class MacSound(private val scope: CoroutineScope, private val line: () -> SoundLine?, private val missing: () -> Unit) {
    /** Whether the person wants the Mac's sound here, and whether the Mac should hear this phone. */
    var isSpeaker by mutableStateOf(false)
        private set
    var isMicrophone by mutableStateOf(false)
        private set

    private var place: Pair<MacAddress, String>? = null
    private var listening: Running? = null
    private var speaking: Running? = null

    private class Running(val job: Job, val hangUp: () -> Unit) {
        fun stop() {
            job.cancel()
            hangUp()
        }
    }

    /** The control is open, there and with this token. */
    fun start(address: MacAddress, token: String) {
        place = address to token
        if (isSpeaker) listen()
        if (isMicrophone) speak()
    }

    fun stop() {
        place = null
        listening?.stop()
        speaking?.stop()
        listening = null
        speaking = null
    }

    fun speaker(isHere: Boolean) {
        isSpeaker = isHere
        listening?.stop()
        listening = null
        if (isHere) listen()
        // With both, the phone has to leave out what it plays itself.
        if (isMicrophone) speak()
    }

    /** Only with the permission to record. */
    fun microphone(isHere: Boolean) {
        isMicrophone = isHere
        speaking?.stop()
        speaking = null
        if (isHere) speak()
    }

    private fun listen() {
        val (address, token) = place ?: return
        listening?.stop()
        listening = again { line ->
            Speaker(address.isFar).use { speaker -> line.listen(address, address.isFar, token, speaker::play) }
        }
    }

    private fun speak() {
        val (address, token) = place ?: return
        speaking?.stop()
        val isSpeaker = isSpeaker
        speaking = again { line -> Microphone(isSpeaker).use { line.speak(address, token, it::record) } }
    }

    /** Connects again after a short loss, for as long as the person wants it. */
    private fun again(hold: (SoundLine) -> End): Running {
        var now: SoundLine? = null
        val job = scope.launch(Dispatchers.IO) {
            while (isActive) {
                val line = line() ?: return@launch
                now = line
                val end = try {
                    if (isActive) hold(line) else return@launch
                } catch (error: IllegalStateException) {
                    // Another app may hold the microphone.
                    Log.w("Sound", "This phone could not do it", error)
                    End.LOST
                }
                if (end == End.MISSING) launch(Dispatchers.Main) { missing() }
                if (end != End.LOST) return@launch
                delay(1_000)
            }
        }
        return Running(job) { now?.hangUp() }
    }
}

/** Plays samples as they come. What comes too late is left out, so that sound and picture stay together. */
private class Speaker(isLow: Boolean) : AutoCloseable {
    private val rate = if (isLow) 24_000 else 48_000
    private val channels = if (isLow) 1 else 2
    private val track = run {
        val mask = if (isLow) AudioFormat.CHANNEL_OUT_MONO else AudioFormat.CHANNEL_OUT_STEREO
        val least = AudioTrack.getMinBufferSize(rate, mask, AudioFormat.ENCODING_PCM_16BIT)
        AudioTrack.Builder()
            .setAudioAttributes(
                AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE).build()
            )
            .setAudioFormat(
                AudioFormat.Builder().setSampleRate(rate).setChannelMask(mask)
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT).build()
            )
            // An uneven network needs a bit of room, and far away it needs more.
            .setBufferSizeInBytes(maxOf(least * 2, rate * channels * 2 * (if (isLow) 250 else 120) / 1_000))
            .setPerformanceMode(AudioTrack.PERFORMANCE_MODE_LOW_LATENCY)
            .setTransferMode(AudioTrack.MODE_STREAM)
            .build()
    }

    init {
        track.startThresholdInFrames = minOf(track.bufferSizeInFrames, rate * (if (isLow) 120 else 50) / 1_000)
        track.play()
    }

    fun play(samples: ByteArray) {
        track.write(samples, 0, samples.size, AudioTrack.WRITE_NON_BLOCKING)
    }

    override fun close() = track.release()
}

/** Records this phone's voice. It exists only once the person has allowed that. */
@SuppressLint("MissingPermission")
private class Microphone(isSpeaker: Boolean) : AutoCloseable {
    private val piece = ByteBuffer.allocateDirect(SoundLine.VOICE_RATE / 50 * 2).order(ByteOrder.LITTLE_ENDIAN)

    // If the Mac's sound also comes out of this phone, Android has to take it out of the voice again.
    private val record = AudioRecord.Builder()
        .setAudioSource(if (isSpeaker) AudioSource.VOICE_COMMUNICATION else AudioSource.VOICE_RECOGNITION)
        .setAudioFormat(
            AudioFormat.Builder().setSampleRate(SoundLine.VOICE_RATE).setChannelMask(AudioFormat.CHANNEL_IN_MONO)
                .setEncoding(AudioFormat.ENCODING_PCM_16BIT).build()
        )
        .setBufferSizeInBytes(SoundLine.VOICE_RATE / 5 * 2)
        .build()

    init {
        check(record.state == AudioRecord.STATE_INITIALIZED) { "The microphone is not free" }
        record.startRecording()
    }

    /** Waits for the next 20 milliseconds. Null once it stopped. */
    fun record(): ByteBuffer? {
        piece.clear()
        val count = record.read(piece, piece.capacity())
        if (count <= 0) return null
        piece.limit(count)
        return piece
    }

    override fun close() = record.release()
}
