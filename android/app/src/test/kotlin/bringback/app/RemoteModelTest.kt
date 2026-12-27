package bringback.app

import bringback.app.RemoteModel.Problem
import bringback.app.RemoteModel.Screen
import bringback.link.RemoteAction
import bringback.link.RemoteState
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertIs
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest

@OptIn(ExperimentalCoroutinesApi::class)
class RemoteModelTest {
    private class World : RemoteWorld {
        override var hasScreenLock = true
        var state: RemoteState = RemoteState.Ready("n")
        var enrolled: RemoteState = RemoteState.Ready("n")
        var isUnlocked = true
        val said = mutableListOf<String>()

        override suspend fun hello() = state

        override suspend fun enroll() = enrolled.also { said += "enroll" }

        override suspend fun open(nonce: String) = if (isUnlocked) RemoteState.Open(120, 30, false) else null

        override suspend fun command(action: RemoteAction, value: Int?): RemoteState {
            said += "$action ${value ?: ""}".trim()
            return if (action ==
                RemoteAction.CLOSE
            ) {
                RemoteState.Ready("m")
            } else {
                RemoteState.Open(120, value ?: 30, false)
            }
        }
    }

    private val world = World()

    private fun TestScope.unlocked() = RemoteModel(backgroundScope, world).apply {
        unlock()
        runCurrent()
    }

    @Test
    fun `opens after the finger, and locks by itself`() = runTest {
        val model = unlocked()
        assertEquals(Screen.Open(120, 30, false), model.screen.value)
        advanceTimeBy(119.seconds)
        runCurrent()
        assertEquals(1, assertIs<Screen.Open>(model.screen.value).left)
        // Using it starts the time again.
        model.press(RemoteAction.VOLUME, 55)
        runCurrent()
        assertEquals(Screen.Open(120, 55, false), model.screen.value)
        advanceTimeBy(121.seconds)
        runCurrent()
        assertEquals(Screen.Locked(), model.screen.value)
        assertEquals(listOf("VOLUME 55", "CLOSE"), world.said)
    }

    @Test
    fun `stays locked without the finger, and says why`() = runTest {
        world.isUnlocked = false
        assertEquals(Screen.Locked(Problem.NOT_UNLOCKED), unlocked().screen.value)
        world.hasScreenLock = false
        assertEquals(Screen.Locked(Problem.NO_SCREEN_LOCK), unlocked().screen.value)
        world.hasScreenLock = true
        world.state = RemoteState.Away
        assertEquals(Screen.Locked(Problem.AWAY), unlocked().screen.value)
    }

    @Test
    fun `asks the person at the Mac the first time`() = runTest {
        world.state = RemoteState.Off
        assertIs<Screen.Open>(unlocked().screen.value)
        assertEquals(listOf("enroll"), world.said)
        world.enrolled = RemoteState.Refused
        assertEquals(Screen.Locked(Problem.REFUSED), unlocked().screen.value)
    }

    @Test
    fun `nothing can be pressed while it is locked`() = runTest {
        val model = RemoteModel(backgroundScope, world)
        model.press(RemoteAction.LOCK)
        model.lock()
        runCurrent()
        assertEquals(emptyList(), world.said)
    }
}
