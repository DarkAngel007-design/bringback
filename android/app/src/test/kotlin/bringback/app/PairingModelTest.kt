package bringback.app

import bringback.app.PairingModel.Problem
import bringback.app.PairingModel.Screen
import bringback.link.Fingerprint
import bringback.link.PairingException
import bringback.link.PairingOffer
import java.io.IOException
import kotlin.test.AfterTest
import kotlin.test.BeforeTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain

@OptIn(ExperimentalCoroutinesApi::class)
class PairingModelTest {
    private val key = "0f".repeat(32)
    private val code = """{"hosts":["192.168.1.20"],"key":"$key","port":50123,"secret":"${"a1".repeat(16)}","v":1}"""

    private inner class World(var saved: PairedMac? = null) : PairingWorld {
        val answer = CompletableDeferred<Unit>()
        var startFails: Exception? = null
        var saveFails = false
        var loadFails = false
        var starts = 0
        override val partings = MutableSharedFlow<Unit>(extraBufferCapacity = 1)

        override suspend fun load() = if (loadFails) throw IOException("damaged") else saved

        override suspend fun save(mac: PairedMac) {
            if (saveFails) throw IOException("full")
            saved = mac
        }

        override suspend fun forget() {
            saved = null
        }

        override suspend fun start(offer: PairingOffer): PairingWorld.Attempt {
            starts++
            startFails?.let { throw it }
            return object : PairingWorld.Attempt {
                override val code = "019089"
                override val mac = PairedMac(offer.mac, "192.168.1.20")

                override suspend fun waitForMac() = answer.await()
            }
        }
    }

    @BeforeTest
    fun start() = Dispatchers.setMain(UnconfinedTestDispatcher())

    @AfterTest
    fun stop() = Dispatchers.resetMain()

    private val world = World()

    private fun scanning() = PairingModel(world).apply { scan() }

    @Test
    fun `unpairing on the Mac shows here at once, but does not end a new pairing`() {
        world.saved = PairedMac(Fingerprint.parse(key)!!, "192.168.1.20")
        val model = PairingModel(world)
        world.partings.tryEmit(Unit)
        assertEquals(Screen.Left, model.screen.value)
        model.scan()
        world.partings.tryEmit(Unit)
        assertEquals(Screen.Scan(), model.screen.value)
    }

    @Test
    fun `first start explains, and a paired phone says so`() {
        assertEquals(Screen.Welcome, PairingModel(world).screen.value)
        world.saved = PairedMac(Fingerprint.parse(key)!!, "192.168.1.20")
        assertEquals(Screen.Paired, PairingModel(world).screen.value)
    }

    @Test
    fun `Mac is saved only after the click`() {
        val model = scanning()
        model.scanned(code)
        assertEquals(Screen.Compare("019089"), model.screen.value)
        assertNull(world.saved)
        world.answer.complete(Unit)
        assertEquals(Screen.Paired, model.screen.value)
        assertEquals(key, world.saved?.key.toString())
    }

    @Test
    fun `the camera sees the code many times but it counts once`() {
        val model = scanning()
        repeat(5) { model.scanned(code) }
        assertEquals(1, world.starts)
    }

    @Test
    fun `other codes keep the camera open`() {
        val model = scanning()
        model.scanned("https://example.com")
        assertEquals(Screen.Scan(sawOtherCode = true), model.screen.value)
        model.scanned(code)
        assertEquals(Screen.Compare("019089"), model.screen.value)
    }

    @Test
    fun `code from another version says to update`() {
        val model = scanning()
        model.scanned(code.replace("\"v\":1", "\"v\":2"))
        assertEquals(Screen.Failed(Problem.OtherVersion), model.screen.value)
    }

    @Test
    fun `nothing is scanned or saved after leaving`() {
        val model = scanning()
        model.scanned(code)
        model.back()
        world.answer.complete(Unit)
        assertEquals(Screen.Welcome, model.screen.value)
        assertNull(world.saved)
        model.scanned(code)
        assertEquals(1, world.starts)
    }

    @Test
    fun `every problem reaches the person`() {
        val problems = mapOf(
            PairingException.Refused("Declined.", "Scan again.") to Problem.Refused("Declined.", "Scan again."),
            PairingException.Unreachable() to Problem.Unreachable,
            PairingException.WrongMac() to Problem.WrongMac,
            PairingException.Interrupted() to Problem.Interrupted
        )
        for ((error, problem) in problems) {
            world.startFails = error
            val model = scanning()
            model.scanned(code)
            assertEquals(Screen.Failed(problem), model.screen.value)
        }
    }

    @Test
    fun `a Mac that cannot be saved or read is not called paired`() {
        world.saveFails = true
        val model = scanning()
        model.scanned(code)
        world.answer.complete(Unit)
        assertEquals(Screen.Failed(Problem.NotSaved), model.screen.value)
        world.loadFails = true
        assertEquals(Screen.Failed(Problem.NotSaved), PairingModel(world).screen.value)
    }

    @Test
    fun `unpairing forgets the Mac`() {
        world.saved = PairedMac(Fingerprint.parse(key)!!, "192.168.1.20")
        val model = PairingModel(world)
        model.unpair()
        assertEquals(Screen.Welcome, model.screen.value)
        assertTrue(world.saved == null)
    }
}
