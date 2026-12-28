package bringback.app

import bringback.app.SoundRoute.Call
import kotlin.test.Test
import kotlin.test.assertEquals

class SoundRouteTest {
    private val buds = Headset("Buds", hasMicrophone = true, isWireless = true)
    private val cable = Headset(null, hasMicrophone = true, isWireless = false)

    private fun call(speaker: Spot, microphone: Spot, headset: Headset? = null) =
        SoundRoute(speaker, microphone, headset).call

    /** The Mac once heard its own voice through the phone, and took it for the person's. */
    @Test
    fun `the microphone must not hear the speaker next to it`() {
        assertEquals(Call.ON_SPEAKER, call(Spot.PHONE, Spot.PHONE))
        // Also if the person has chosen the phone although earphones are there.
        assertEquals(Call.ON_SPEAKER, call(Spot.PHONE, Spot.PHONE, buds))
        assertEquals(Call.ON_SPEAKER, call(Spot.PHONE, Spot.HEADSET, cable))
    }

    @Test
    fun `one alone keeps its good sound`() {
        assertEquals(Call.NONE, call(Spot.PHONE, Spot.MAC))
        assertEquals(Call.NONE, call(Spot.MAC, Spot.PHONE))
        assertEquals(Call.NONE, call(Spot.MAC, Spot.MAC, buds))
    }

    @Test
    fun `earphones are not heard, and keep their good sound`() {
        assertEquals(Call.NONE, call(Spot.HEADSET, Spot.PHONE, buds))
        assertEquals(Call.NONE, call(Spot.HEADSET, Spot.HEADSET, cable))
    }

    @Test
    fun `wireless earphones listen only in a call`() {
        assertEquals(Call.ON_HEADSET, call(Spot.HEADSET, Spot.HEADSET, buds))
        assertEquals(Call.ON_HEADSET, call(Spot.MAC, Spot.HEADSET, buds))
    }

    @Test
    fun `earphones take over when they come, and give back when they go`() {
        val wish = SoundWish.of(Spot.PHONE, hasHeadset = false)
        assertEquals(Spot.PHONE, SoundRoute.of(wish, SoundWish.MAC, null).speaker)
        assertEquals(Spot.HEADSET, SoundRoute.of(wish, SoundWish.MAC, buds).speaker)
        assertEquals(Spot.PHONE, SoundRoute.of(SoundWish.of(Spot.HEADSET, true), SoundWish.MAC, null).speaker)
    }

    @Test
    fun `whoever chooses the phone with earphones on keeps the phone`() {
        val wish = SoundWish.of(Spot.PHONE, hasHeadset = true)
        assertEquals(Spot.PHONE, SoundRoute.of(wish, wish, buds).speaker)
        assertEquals(Spot.PHONE, SoundRoute.of(wish, wish, buds).microphone)
    }

    /** Such as a wireless speaker, or headphones without one. */
    @Test
    fun `what cannot listen is not asked to`() {
        val deaf = Headset("Box", hasMicrophone = false, isWireless = true)
        val route = SoundRoute.of(SoundWish.HERE, SoundWish.HERE, deaf)
        assertEquals(Spot.HEADSET to Spot.PHONE, route.speaker to route.microphone)
        assertEquals(Call.NONE, route.call)
    }
}
