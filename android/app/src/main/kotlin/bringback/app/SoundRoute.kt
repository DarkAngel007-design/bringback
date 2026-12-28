package bringback.app

/** Where the Mac's sound comes out, or where the Mac listens. */
enum class Spot { MAC, PHONE, HEADSET }

/** What the person has chosen. Earphones come and go, so this can be another place than the one in use. */
enum class SoundWish {
    MAC,

    /** Earphones if there are any, and otherwise the phone itself. */
    HERE,

    /** The phone itself, also with earphones connected. */
    PHONE;

    fun spot(hasHeadset: Boolean): Spot = when (this) {
        MAC -> Spot.MAC
        HERE -> if (hasHeadset) Spot.HEADSET else Spot.PHONE
        PHONE -> Spot.PHONE
    }

    companion object {
        /** Without earphones, whoever connects some later wants to hear it there, as with everything on a phone. */
        fun of(spot: Spot, hasHeadset: Boolean): SoundWish = when (spot) {
            Spot.MAC -> MAC
            Spot.HEADSET -> HERE
            Spot.PHONE -> if (hasHeadset) PHONE else HERE
        }
    }
}

/** Earphones, headphones, or a speaker that is connected to this phone. */
data class Headset(
    /** Null if Android does not know it. */
    val name: String?,
    val hasMicrophone: Boolean,
    /** Bluetooth carries a voice only as part of a call. */
    val isWireless: Boolean
)

/** Everything that decides how this phone plays and records. */
data class SoundRoute(val speaker: Spot, val microphone: Spot, val headset: Headset?) {
    enum class Call { NONE, ON_SPEAKER, ON_HEADSET }

    /**
     * Whether Android has to believe that there is a call.
     *
     * On the phone's own speaker, a microphone next to it would hear the Mac, and the Mac would hear itself. Android
     * takes that out only in a call. A wireless microphone works only in one. In every other case the sound is better
     * without.
     */
    val call: Call = when {
        microphone == Spot.HEADSET && headset?.isWireless == true -> Call.ON_HEADSET
        microphone != Spot.MAC && speaker == Spot.PHONE -> Call.ON_SPEAKER
        else -> Call.NONE
    }

    companion object {
        fun of(speaker: SoundWish, microphone: SoundWish, headset: Headset?): SoundRoute =
            SoundRoute(speaker.spot(headset != null), microphone.spot(headset?.hasMicrophone == true), headset)
    }
}
