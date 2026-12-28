package bringback.app

import bringback.app.RemoteModel.Problem
import bringback.app.RemoteModel.Screen
import bringback.link.Job
import bringback.link.JobState
import bringback.link.RemoteAction
import bringback.link.RemoteState
import java.io.IOException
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

        var job: Job? = null
        var answersPlan = "plan_1"
        var quick: RemoteState.Quick? = null

        override suspend fun job() = job

        override suspend fun decide(job: Job, isApproved: Boolean): Job? {
            said += "$isApproved ${job.plan?.id}"
            return if (job.plan?.id == answersPlan) job.copy(state = JobState.RUNNING, step = 1) else null
        }

        override suspend fun hello() = state

        var problem: IOException? = null

        override suspend fun enroll() = enrolled.also {
            said += "enroll"
            problem?.let { throw it }
        }

        override suspend fun open(nonce: String) = if (isUnlocked) RemoteState.Open(120, 30, false) else null

        override suspend fun command(action: RemoteAction, value: Int?): RemoteState {
            said += "$action ${value ?: ""}".trim()
            return if (action ==
                RemoteAction.CLOSE
            ) {
                RemoteState.Ready("m")
            } else {
                RemoteState.Open(120, value ?: 30, false, quick = quick)
            }
        }
    }

    private val world = World()

    private fun TestScope.unlocked() = RemoteModel(backgroundScope, world).apply {
        unlock()
        runCurrent()
    }

    /** It is a part of Android that can be busy or gone for a moment. */
    @Test
    fun `a key store that does not answer only keeps it locked`() = runTest {
        world.state = RemoteState.Off
        world.problem = IOException("No key")
        val model = unlocked()
        assertEquals(Screen.Locked(Problem.NOT_UNLOCKED), model.screen.value)
        world.problem = null
        model.unlock()
        runCurrent()
        assertIs<Screen.Open>(model.screen.value)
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
    fun `muting shows at once, and only where the Mac can do it`() = runTest {
        val model = unlocked()
        model.press(RemoteAction.MUTE)
        assertEquals(null, assertIs<Screen.Open>(model.screen.value).quick)
        runCurrent()
        world.quick = RemoteState.Quick(true, false, 82, true)
        model.press(RemoteAction.STATUS)
        runCurrent()
        model.press(RemoteAction.MUTE)
        assertEquals(true, assertIs<Screen.Open>(model.screen.value).quick?.isMuted)
        runCurrent()
        model.press(RemoteAction.VOLUME, 20)
        assertEquals(false, assertIs<Screen.Open>(model.screen.value).quick?.isMuted)
        runCurrent()
        world.quick = RemoteState.Quick(true, null, null, false)
        model.press(RemoteAction.STATUS)
        runCurrent()
        model.press(RemoteAction.MUTE)
        assertEquals(null, assertIs<Screen.Open>(model.screen.value).quick?.isMuted)
    }

    private fun waiting(plan: String) = Job(
        "job_1",
        JobState.AWAITING_APPROVAL,
        null,
        null,
        Job.Plan(plan, "Make notes", listOf("Read", "Write"), Job.Model("m", false))
    )

    @Test
    fun `a plan shows only while the remote is open, and exactly that one is answered`() = runTest {
        world.job = waiting("plan_1")
        val model = RemoteModel(backgroundScope, world)
        runCurrent()
        assertEquals(null, model.job.value)
        model.unlock()
        runCurrent()
        assertEquals("plan_1", model.job.value?.plan?.id)
        advanceTimeBy(30.seconds)
        model.decide(model.job.value!!, true)
        runCurrent()
        assertEquals(JobState.RUNNING, model.job.value?.state)
        assertEquals(120, assertIs<Screen.Open>(model.screen.value).left)
        model.lock()
        assertEquals(null, model.job.value)
    }

    @Test
    fun `a plan that has changed meanwhile is shown again, not approved`() = runTest {
        world.job = waiting("plan_1")
        val model = unlocked()
        world.answersPlan = "plan_2"
        world.job = waiting("plan_2")
        model.decide(waiting("plan_1"), true)
        runCurrent()
        assertEquals("plan_2", model.job.value?.plan?.id)
        assertEquals(JobState.AWAITING_APPROVAL, model.job.value?.state)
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
