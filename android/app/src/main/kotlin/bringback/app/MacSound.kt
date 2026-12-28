package bringback.app

import android.annotation.SuppressLint
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.MediaRecorder.AudioSource
import android.media.audiofx.AcousticEchoCanceler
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
 * [call] keeps the Mac from hearing itself. [line] makes a new connection. [missing] is called when the Mac cannot do
 * it yet, with true if that is about the microphone.
 */
class MacSound(
    private val scope: CoroutineScope,
    private val call: () -> SpeakerCall,
    private val line: () -> SoundLine?,
    private val missing: (Boolean) -> Unit
) {
    /** Whether the person wants the Mac's sound here, and whether the Mac should hear this phone. */
    var isSpeaker by mutableStateOf(false)
        private set
    var isMicrophone by mutableStateOf(false)
        private set

    private var place: Pair<MacAddress, String>? = null
    private var listening: Running? = null
    private var speaking: Running? = null
    private var isCall = false

    private class Running(val job: Job, val hangUp: () -> Unit) {
        fun stop() {
            job.cancel()
            hangUp()
        }
    }

    /** The control is open, there and with this token. */
    fun start(address: MacAddress, token: String) {
        place = address to token
        call().watch(::arrange)
        arrange(listensAgain = true, speaksAgain = true)
    }

    fun stop() {
        if (place == null) return
        place = null
        call().ignore()
        listening?.stop()
        speaking?.stop()
        listening = null
        speaking = null
        if (isCall) call().end()
        isCall = false
    }

    fun speaker(isHere: Boolean) {
        isSpeaker = isHere
        arrange(listensAgain = true)
    }

    /** Only with the permission to record. */
    fun microphone(isHere: Boolean) {
        isMicrophone = isHere
        arrange(speaksAgain = true)
    }

    /** Both have to begin again once this becomes a call or stops being one. Otherwise only what was changed does. */
    private fun arrange(listensAgain: Boolean = false, speaksAgain: Boolean = false) {
        if (place == null) return
        val needsCall = needsCall(isSpeaker, isMicrophone, call().outputs)
        val isDifferent = needsCall != isCall
        if (listensAgain || isDifferent) {
            listening?.stop()
            listening = null
        }
        if (speaksAgain || isDifferent) {
            speaking?.stop()
            speaking = null
        }
        when {
            !isDifferent -> Unit
            needsCall -> call().begin()
            else -> call().end()
        }
        isCall = needsCall
        if (isSpeaker && listening == null) listen()
        if (isMicrophone && speaking == null) speak()
    }

    private fun arrange() = arrange(listensAgain = false)

    private fun listen() {
        val (address, token) = place ?: return
        val isCall = isCall
        listening = again(isMicrophone = false) { line ->
            Speaker(address.isFar, isCall).use { speaker -> line.listen(address, address.isFar, token, speaker::play) }
        }
    }

    private fun speak() {
        val (address, token) = place ?: return
        val isCall = isCall
        speaking =
            again(isMicrophone = true) { line -> Microphone(isCall).use { line.speak(address, token, it::record) } }
    }

    /** Connects again after a short loss, for as long as the person wants it. */
    private fun again(isMicrophone: Boolean, hold: (SoundLine) -> End): Running {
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
                if (end == End.MISSING) launch(Dispatchers.Main) { missing(isMicrophone) }
                if (end != End.LOST) return@launch
                delay(1_000)
            }
        }
        return Running(job) { now?.hangUp() }
    }
}

/** Plays samples as they come. What comes too late is left out, so that sound and picture stay together. */
private class Speaker(isLow: Boolean, isCall: Boolean) : AutoCloseable {
    private val rate = if (isLow) 24_000 else 48_000
    private val channels = if (isLow) 1 else 2
    private val track = run {
        val mask = if (isLow) AudioFormat.CHANNEL_OUT_MONO else AudioFormat.CHANNEL_OUT_STEREO
        val least = AudioTrack.getMinBufferSize(rate, mask, AudioFormat.ENCODING_PCM_16BIT)
        AudioTrack.Builder()
            .setAudioAttributes(
                // Android takes only the sound of a call out of the voice, and not music.
                if (isCall) {
                    AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build()
                } else {
                    AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE).build()
                }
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
private class Microphone(isCall: Boolean) : AutoCloseable {
    private val piece = ByteBuffer.allocateDirect(SoundLine.VOICE_RATE / 50 * 2).order(ByteOrder.LITTLE_ENDIAN)

    // In a call, Android takes what this phone plays out of the voice again.
    private val record = AudioRecord.Builder()
        .setAudioSource(if (isCall) AudioSource.VOICE_COMMUNICATION else AudioSource.VOICE_RECOGNITION)
        .setAudioFormat(
            AudioFormat.Builder().setSampleRate(SoundLine.VOICE_RATE).setChannelMask(AudioFormat.CHANNEL_IN_MONO)
                .setEncoding(AudioFormat.ENCODING_PCM_16BIT).build()
        )
        .setBufferSizeInBytes(SoundLine.VOICE_RATE / 5 * 2)
        .build()

    // Most phones do it for every call, and some only if somebody asks.
    private val canceler = if (isCall && AcousticEchoCanceler.isAvailable()) {
        AcousticEchoCanceler.create(record.audioSessionId)?.apply { enabled = true }
    } else {
        null
    }

    init {
        check(record.state == AudioRecord.STATE_INITIALIZED) { "The microphone is not free" }
        record.startRecording()
    }

    /** Waits for the next 20 milliseconds. */
    fun record(): ByteBuffer {
        piece.clear()
        val count = record.read(piece, piece.capacity())
        // Such as when Android has started its sound anew. Then it begins again, and does not fall silent for good.
        check(count > 0) { "The microphone stopped: $count" }
        piece.limit(count)
        return piece
    }

    override fun close() {
        canceler?.release()
        record.release()
    }
}
