package bringback.app

import android.content.Context
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Build
import android.util.Log

/** What Android calls the things that people put on or into their ears. It cannot tell a wireless speaker apart. */
private val WIRELESS = listOf(
    AudioDeviceInfo.TYPE_BLE_HEADSET,
    AudioDeviceInfo.TYPE_BLUETOOTH_A2DP,
    AudioDeviceInfo.TYPE_HEARING_AID
)
private val WIRED = listOf(
    AudioDeviceInfo.TYPE_USB_HEADSET,
    AudioDeviceInfo.TYPE_WIRED_HEADSET,
    AudioDeviceInfo.TYPE_WIRED_HEADPHONES
)

/** The same earphones have another type while they are part of a call. */
private val WIRELESS_VOICE = listOf(AudioDeviceInfo.TYPE_BLE_HEADSET, AudioDeviceInfo.TYPE_BLUETOOTH_SCO)

/**
 * Knows what is connected to this phone, and tells Android when there is a call. Only then does it know which sound it
 * has to take out of the voice, and only then do wireless earphones listen. See decisions 078 and 084.
 */
class SpeakerCall(context: Context) {
    private val audio = context.getSystemService(AudioManager::class.java)
    private var watch: AudioDeviceCallback? = null

    val headset: Headset?
        get() {
            val output = output(Spot.HEADSET) ?: return null
            val isWireless = output.type in WIRELESS
            return Headset(
                // Android gives everything with a cable the name of the phone.
                output.productName?.toString()?.trim()?.takeIf { it.isNotEmpty() && it != Build.MODEL },
                if (isWireless) voice() != null else input(Spot.HEADSET) != null,
                isWireless
            )
        }

    /** What plays there, or null if Android should decide. */
    fun output(spot: Spot): AudioDeviceInfo? = when (spot) {
        Spot.MAC -> null
        Spot.PHONE -> outputs().find { it.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER }
        // The last thing that somebody plugs in is usually a cable.
        Spot.HEADSET -> (WIRED + WIRELESS).firstNotNullOfOrNull { type -> outputs().find { it.type == type } }
    }

    /** What listens there. Wireless earphones are not among them, because they need a call. */
    fun input(spot: Spot): AudioDeviceInfo? {
        val types = when (spot) {
            Spot.MAC -> return null
            Spot.PHONE -> listOf(AudioDeviceInfo.TYPE_BUILTIN_MIC)
            Spot.HEADSET -> WIRED
        }
        return audio.getDevices(AudioManager.GET_DEVICES_INPUTS).find { it.type in types }
    }

    private fun outputs() = audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS)

    private fun voice() = audio.availableCommunicationDevices.find { it.type in WIRELESS_VOICE }

    /** [changed] is called when earphones come or go, until [ignore]. */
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

    fun begin(call: SoundRoute.Call) {
        audio.mode = AudioManager.MODE_IN_COMMUNICATION
        // Or it would play at the ear.
        val device = if (call == SoundRoute.Call.ON_HEADSET) {
            voice()
        } else {
            audio.availableCommunicationDevices.find { it.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER }
        }
        val isThere = device != null && audio.setCommunicationDevice(device)
        // Android refuses both without a word, for example during a real call.
        if (audio.mode != AudioManager.MODE_IN_COMMUNICATION || !isThere) {
            Log.w("Sound", "Android did not begin a call: $call")
        }
    }

    fun end() {
        audio.clearCommunicationDevice()
        audio.mode = AudioManager.MODE_NORMAL
    }
}
