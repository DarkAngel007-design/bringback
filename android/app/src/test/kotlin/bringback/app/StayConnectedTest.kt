package bringback.app

import bringback.app.StayConnected.State
import bringback.link.LiveLine
import bringback.link.MacAddress
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.time.Duration.Companion.minutes
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest

@OptIn(ExperimentalCoroutinesApi::class)
class StayConnectedTest {
    private val place = MacAddress("10.0.0.2", 1234)

    private class World : Line {
        var mac: MacAddress? = null
        var isLetIn = true
        var end = CompletableDeferred<Unit>()
        val searches = mutableListOf<Boolean>()

        override suspend fun find(isThorough: Boolean): MacAddress? {
            searches += isThorough
            return mac
        }

        override suspend fun hold(address: MacAddress, opened: () -> Unit): LiveLine.End {
            if (!isLetIn) return LiveLine.End.BLOCKED
            opened()
            end.await()
            return LiveLine.End.LOST
        }

        val looks = mutableListOf<Boolean>()

        override suspend fun hasBetter(address: MacAddress, isThorough: Boolean): Boolean {
            looks += isThorough
            return address != mac
        }

        override fun hangUp() {
            end.complete(Unit)
            end = CompletableDeferred()
        }
    }

    /** After a restart of the Mac, phones at home once stayed on the long way over the internet. */
    @Test
    fun `goes to the short way once it is there`() = runTest {
        val far = MacAddress(Anywhere.HERE, 1)
        world.mac = far
        val connection = start()
        advanceTimeBy(20.seconds)
        assertEquals(far, connection.address)
        assertEquals(listOf(false, false), world.looks)
        world.mac = place
        advanceTimeBy(30.seconds)
        runCurrent()
        assertEquals(place, connection.address)
        assertEquals(true, world.looks[2])
        // And it stays there.
        val searches = world.searches.size
        advanceTimeBy(20.minutes)
        assertEquals(searches, world.searches.size)
    }

    private val world = World()

    private fun TestScope.start() = StayConnected(world, listOf(1.seconds, 10.seconds, 60.seconds)).also {
        backgroundScope.launch { it.run() }
        runCurrent()
    }

    @Test
    fun `comes back by itself when the line breaks`() = runTest {
        world.mac = place
        val connection = start()
        assertEquals(State.Here(place), connection.state.value)
        assertEquals(place, connection.address)

        world.end.complete(Unit)
        world.end = CompletableDeferred()
        runCurrent()
        assertEquals(State.Away, connection.state.value)
        assertEquals(null, connection.address)
        advanceTimeBy(1.1.seconds)
        assertEquals(State.Here(place), connection.state.value)
    }

    @Test
    fun `asks less and less often while the Mac is away`() = runTest {
        start()
        advanceTimeBy(10.minutes)
        // Two short pauses, and then one a minute.
        assertEquals(12, world.searches.size)
        assertEquals(listOf(true, true, true, false), world.searches.take(4))
    }

    @Test
    fun `looks at once when something has changed`() = runTest {
        val connection = start()
        advanceTimeBy(5.minutes)
        val before = world.searches.size
        world.mac = place
        connection.nudge()
        runCurrent()
        assertEquals(before + 1, world.searches.size)
        assertEquals(true, world.searches.last())
        assertEquals(State.Here(place), connection.state.value)
    }

    @Test
    fun `a Mac that does not let us in is not asked all the time`() = runTest {
        world.mac = place
        world.isLetIn = false
        val connection = start()
        advanceTimeBy(1.minutes)
        // Not the same as a Mac that is away: here, the person can do something.
        assertEquals(State.Trouble(LiveLine.End.BLOCKED), connection.state.value)
        assertEquals(3, world.searches.size)
    }

    @Test
    fun `says the same wherever the phone is`() {
        val atHome = StayConnected.State.Here(place)
        val farAway = StayConnected.State.Here(MacAddress(Anywhere.HERE, 1234))
        assertEquals(atHome.words(isWaiting = false), farAway.words(isWaiting = false))
    }
}
