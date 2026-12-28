package bringback.link

import bringback.link.ScreenLine.Kind
import bringback.link.SoundLine.End
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.KeyPairGenerator
import java.security.PrivateKey
import java.security.Signature
import java.security.spec.ECGenParameterSpec
import java.util.concurrent.CountDownLatch
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertIs
import kotlin.test.assertNotNull
import kotlin.test.assertTrue
import kotlinx.coroutines.runBlocking
import org.junit.jupiter.api.Timeout

/** Against the real Mac code. */
@Timeout(60)
class ControlTest {
    private val phone = RealMac.phone()
    private val keys = KeyPairGenerator.getInstance("EC").run {
        initialize(ECGenParameterSpec("secp256r1"))
        generateKeyPair()
    }
    private val screen = DisplayLine.Screen(1080, 2340, isLow = false)

    private fun PrivateKey.sign(bytes: ByteArray) = Signature.getInstance("SHA256withECDSA").run {
        initSign(this@sign)
        update(bytes)
        sign()
    }

    private fun with(block: suspend (RealMac, Remote, MacAddress) -> Unit) = RealMac().use { mac ->
        mac.ask("trust ${phone.fingerprint}")
        val address = MacAddress("127.0.0.1", mac.ask("serve").getValue("port").toInt())
        runBlocking { block(mac, Remote(phone, mac.key, RemotePurpose.CONTROL) { address }, address) }
    }

    private suspend fun Remote.unlock(): String {
        val ready = assertIs<RemoteState.Ready>(enroll(keys.public.encoded))
        assertIs<RemoteState.Open>(open(ready.nonce, keys.private.sign(proof(ready.nonce))))
        return assertNotNull(token)
    }

    @Test
    fun `sees the screen only with the token, and until it is locked`() = with { mac, control, address ->
        mac.ask("display fake")
        var parts = 0
        val line = DisplayLine(phone, mac.key)
        assertEquals(DisplayLine.End.OVER, line.hold(address, screen, "0".repeat(64)) { _, _ -> parts++ })
        assertEquals(0, parts)
        val token = control.unlock()
        var end: DisplayLine.End? = null
        val looking = thread { end = line.hold(address, screen, token) { kind, _ -> if (kind == Kind.ALIVE) parts++ } }
        while (parts < 3) Thread.sleep(10)
        control.command(RemoteAction.CLOSE)
        looking.join()
        assertEquals(DisplayLine.End.OVER, end)
    }

    @Test
    fun `chooses one of the displays, and draws the pointer itself`() = with { mac, control, address ->
        mac.ask("display fake")
        val token = control.unlock()
        val line = DisplayLine(phone, mac.key)
        var displays = 0
        line.hold(address, screen.copy(number = 1), token, { displays = it }) { _, _ -> line.hangUp() }
        assertEquals(2, displays)
        val seen = mac.ask("display")
        assertEquals("1" to "1", seen.getValue("number") to seen.getValue("hides"))
        // A phone that is one more display has no say in this.
        mac.ask("display want-fake")
        line.hold(address, screen) { _, _ -> line.hangUp() }
        assertEquals("0", mac.ask("display").getValue("hides"))
    }

    @Test
    fun `a Mac that may not show its screen says so`() = with { mac, control, address ->
        val token = control.unlock()
        // Nothing to show is the same for the phone as not being allowed to.
        val end = DisplayLine(phone, mac.key).hold(address, screen, token) { _, _ -> }
        assertEquals(DisplayLine.End.NOT_ALLOWED, end)
        // The token still counts, so the pointer goes on.
        assertIs<RemoteState.Open>(control.command(RemoteAction.STATUS))
    }

    @Test
    fun `lists apps and menus, and chooses only what is still there`() = with { mac, control, address ->
        val desk = Desk(phone, mac.key)
        assertEquals(null, desk.apps(address, "0".repeat(64)))
        val token = control.unlock()
        val (app, apps) = assertNotNull(desk.apps(address, token))
        assertEquals("Notes", app)
        assertEquals(listOf("Notes" to true, "Mail" to false), apps.map { it.name to it.isFront })
        assertEquals(listOf(1, 2, 3), apps.first().icon?.map { it.toInt() })
        val file = assertNotNull(desk.menus(address, token)).items.first()
        assertEquals("File", file.title)
        assertEquals(listOf("New Note" to "⌘N", "Share" to null), file.items?.map { it.title to it.keys })
        assertEquals(listOf(true, false), file.items?.map { it.isEnabled })
        assertTrue(desk.open(address, token, apps.last()))
        val new = assertNotNull(file.items).first()
        assertTrue(desk.choose(address, token, new))
        assertEquals(false, desk.choose(address, token, new.copy(title = "Delete Everything")))
    }

    @Test
    fun `unlocks the Mac only when control is open, and only with the right password`() = with { mac, control, _ ->
        mac.ask("mac-locked")
        assertEquals(null, control.unlock("right"))
        val ready = assertIs<RemoteState.Ready>(control.enroll(keys.public.encoded))
        val open = assertIs<RemoteState.Open>(control.open(ready.nonce, keys.private.sign(control.proof(ready.nonce))))
        assertTrue(open.isLocked)
        assertEquals(UnlockResult.WRONG, control.unlock("guess"))
        assertEquals(UnlockResult.UNLOCKED, control.unlock("right"))
        assertEquals(false, assertIs<RemoteState.Open>(control.command(RemoteAction.STATUS)).isLocked)
        assertIs<RemoteState.Open>(control.command(RemoteAction.KEEP_UNLOCKED))
        // A return would send half of it, so the Mac does not take it.
        assertEquals(null, control.unlock("two\nlines"))
    }

    @Test
    fun `covers the Mac only when control is open`() = with { _, control, _ ->
        control.command(RemoteAction.COVER)
        control.unlock()
        fun covered(action: RemoteAction) =
            runBlocking { assertIs<RemoteState.Open>(control.command(action)).isCovered }
        assertEquals(false, covered(RemoteAction.STATUS))
        assertTrue(covered(RemoteAction.COVER))
        assertTrue(covered(RemoteAction.STATUS))
        assertEquals(false, covered(RemoteAction.UNCOVER))
    }

    @Test
    fun `hears when the Mac locks, can unlock it again, and hears when its person is back`() =
        with { mac, control, address ->
            val heard = LinkedBlockingQueue<LiveNews>()
            val here = CountDownLatch(1)
            val holding = thread {
                try {
                    runBlocking { LiveLine(phone, mac.key).hold(address, 5000, heard::add) { here.countDown() } }
                } catch (_: InterruptedException) {
                    // The end of this test hangs up like that.
                }
            }
            assertTrue(here.await(10, TimeUnit.SECONDS))
            control.unlock()
            control.command(RemoteAction.COVER)
            mac.ask("mac-locked")
            fun next() = generateSequence { heard.poll(10, TimeUnit.SECONDS) }.first { it is LiveNews.Control }
            assertEquals(LiveNews.Control(isLocked = true, isCovered = true), next())
            // Without another finger for the control itself.
            assertEquals(UnlockResult.UNLOCKED, control.unlock("right"))
            mac.ask("mac-unlocked")
            assertEquals(LiveNews.Control(isLocked = false, isCovered = false), next())
            holding.interrupt()
        }

    @Test
    fun `the key for the remote does not open control`() = with { mac, control, address ->
        val ready = assertIs<RemoteState.Ready>(control.enroll(keys.public.encoded))
        val remote = Remote(phone, mac.key) { address }
        assertIs<RemoteState.Ready>(control.open(ready.nonce, keys.private.sign(remote.proof(ready.nonce))))
        assertEquals(null, control.token)
    }

    @Test
    fun `the Mac understands every finger and key`() = with { mac, control, address ->
        val token = control.unlock()
        val line = LiveLine(phone, mac.key)
        val holding = thread {
            try {
                runBlocking { line.hold(address, 5000) { } }
            } catch (_: InterruptedException) {
                // The end of this test hangs up like that.
            }
        }
        assertEquals("here", mac.ask("live")["event"])
        val all = listOf(
            ControlInput.Move(1.5f, -2f) to "move(across: 1.5, down: -2.0)",
            ControlInput.Place(0.25f, 1f) to "place(across: 0.25, down: 1.0)",
            ControlInput.Scroll(0f, 30f) to "scroll(across: 0.0, down: 30.0)",
            ControlInput.Click to "click",
            ControlInput.RightClick to "rightClick",
            ControlInput.Press to "press",
            ControlInput.Release to "release",
            ControlInput.With(setOf(ControlInput.Held.COMMAND), ControlInput.Text("c")) to
                "holding(Set([Core.ControlInput.Held.command]), Core.ControlInput.text(\"c\"))",
            ControlInput.Text("Grüße 👋") to "text(\"Grüße 👋\")"
        ) + ControlInput.Key.entries.map { ControlInput.KeyPress(it) to null } +
            ControlInput.What.entries.map { ControlInput.Gesture(it) to null }
        for ((input, expected) in all) {
            assertTrue(line.say(LiveMessage.Input(token, input)))
            val event = mac.ask("live")
            assertEquals("input", event["event"])
            assertEquals(token, event["token"])
            if (expected != null) assertEquals(expected, event["did"])
        }
        holding.interrupt()
        holding.join()
    }

    @Test
    fun `plays the Mac's sound only with the token, and until it is locked`() = with { mac, control, address ->
        mac.ask("sound fake")
        var heard = 0
        assertEquals(End.OVER, SoundLine(phone, mac.key).listen(address, true, "0".repeat(64)) { heard += it.size })
        assertEquals(0, heard)
        val token = control.unlock()
        var end: End? = null
        val listening = thread { end = SoundLine(phone, mac.key).listen(address, true, token) { heard += it.size } }
        while (heard < 20_000) Thread.sleep(10)
        assertEquals("1", mac.ask("sound")["low"])
        control.command(RemoteAction.CLOSE)
        listening.join()
        assertEquals(End.OVER, end)
        while (mac.ask("sound")["closed"] != "1") Thread.sleep(20)
    }

    @Test
    fun `the Mac hears the phone until it hangs up`() = with { mac, control, address ->
        mac.ask("sound voice")
        val token = control.unlock()
        val line = SoundLine(phone, mac.key)
        val voice = ByteBuffer.allocate(960).order(ByteOrder.LITTLE_ENDIAN)
        repeat(480) { voice.putShort(12_345) }
        var end: End? = null
        val speaking = thread {
            end = line.speak(address, token) {
                Thread.sleep(5)
                voice.rewind()
            }
        }
        while ((mac.ask("sound")["hears"] ?: "0").toInt() < 4_800) Thread.sleep(20)
        assertEquals("12345", mac.ask("sound")["loudest"])
        line.hangUp()
        speaking.join()
        assertEquals(End.OVER, end)
    }

    @Test
    fun `the voice ends with the control, and a Mac without the driver says so`() = with { mac, control, address ->
        val piece = { ByteBuffer.allocate(960).also { Thread.sleep(5) } }
        val token = control.unlock()
        mac.ask("sound off")
        assertEquals(End.MISSING, SoundLine(phone, mac.key).speak(address, token, piece))
        mac.ask("sound voice")
        assertEquals(End.OVER, SoundLine(phone, mac.key).speak(address, "0".repeat(64), piece))
        assertEquals("0", mac.ask("sound")["hears"])
        val speaking = thread { SoundLine(phone, mac.key).speak(address, token, piece) }
        while (mac.ask("sound")["hears"] == "0") Thread.sleep(10)
        control.command(RemoteAction.CLOSE)
        speaking.join()
        val heard = mac.ask("sound")["hears"]
        Thread.sleep(100)
        assertEquals(heard, mac.ask("sound")["hears"])
    }
}
