package bringback.app

import android.content.Context
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.util.Log

/**
 * Whether this phone has to treat the Mac's sound and the person's voice as a call. [outputs] are the types of
 * everything that it could play on.
 *
 * Otherwise its microphone hears its own speaker, and the Mac hears itself. With headphones, that cannot happen, and
 * outside of a call the sound is better.
 */
fun needsCall(isSpeaker: Boolean, isMicrophone: Boolean, outputs: List<Int>): Boolean =
    isSpeaker && isMicrophone && outputs.none { it in HEADPHONES }

private val HEADPHONES = setOf(
    AudioDeviceInfo.TYPE_WIRED_HEADSET,
    AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
    AudioDeviceInfo.TYPE_USB_HEADSET,
    AudioDeviceInfo.TYPE_BLUETOOTH_A2DP,
    AudioDeviceInfo.TYPE_BLE_HEADSET,
    AudioDeviceInfo.TYPE_HEARING_AID
)

/**
 * Tells Android that there is a call on this phone's speaker. Only then does it know which sound it has to take out of
 * the voice. See decision 078.
 */
class SpeakerCall(context: Context) {
    private val audio = context.getSystemService(AudioManager::class.java)
    private var watch: AudioDeviceCallback? = null

    val outputs: List<Int> get() = audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS).map { it.type }

    /** [changed] is called when headphones come or go, until [ignore]. */
    fun watch(changed: () -> Unit) {
        if (watch != null) return
        watch = object : AudioDeviceCallback() {
            override fun onAudioDevicesAdded(devices: Array<out AudioDeviceInfo>) = changed()

            override fun onAudioDevicesRemoved(devices: Array<out AudioDeviceInfo>) = changed()
        }.also { audio.registerAudioDeviceCallback(it, null) }
    }

    fun ignore() {
        watch?.let(audio::unregisterAudioDeviceCallback)
        watch = null
    }

    fun begin() {
        audio.mode = AudioManager.MODE_IN_COMMUNICATION
        // Or it would play at the ear.
        val speaker = audio.availableCommunicationDevices.find { it.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER }
        val isLoud = speaker != null && audio.setCommunicationDevice(speaker)
        // Android refuses both without a word, for example during a real call.
        if (audio.mode != AudioManager.MODE_IN_COMMUNICATION || !isLoud) {
            Log.w("Sound", "Android may not take the Mac's sound out of the voice")
        }
    }

    fun end() {
        audio.clearCommunicationDevice()
        audio.mode = AudioManager.MODE_NORMAL
    }
}
