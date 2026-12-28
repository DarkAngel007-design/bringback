package bringback.app

import android.media.AudioDeviceInfo.TYPE_BLUETOOTH_A2DP
import android.media.AudioDeviceInfo.TYPE_BUILTIN_EARPIECE
import android.media.AudioDeviceInfo.TYPE_BUILTIN_SPEAKER
import android.media.AudioDeviceInfo.TYPE_WIRED_HEADPHONES
import kotlin.test.Test
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class SpeakerCallTest {
    private val phone = listOf(TYPE_BUILTIN_EARPIECE, TYPE_BUILTIN_SPEAKER)

    /** The Mac once heard its own voice through the phone, and took it for the person's. */
    @Test
    fun `the microphone must not hear the speaker next to it`() {
        assertTrue(needsCall(isSpeaker = true, isMicrophone = true, phone))
    }

    @Test
    fun `one alone keeps its good sound`() {
        assertFalse(needsCall(isSpeaker = true, isMicrophone = false, phone))
        assertFalse(needsCall(isSpeaker = false, isMicrophone = true, phone))
    }

    @Test
    fun `headphones are not heard`() {
        assertFalse(needsCall(isSpeaker = true, isMicrophone = true, phone + TYPE_WIRED_HEADPHONES))
        assertFalse(needsCall(isSpeaker = true, isMicrophone = true, phone + TYPE_BLUETOOTH_A2DP))
    }
}
