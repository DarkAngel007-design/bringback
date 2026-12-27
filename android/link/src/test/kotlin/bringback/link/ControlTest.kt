package bringback.link

import bringback.link.ScreenLine.Kind
import java.security.KeyPairGenerator
import java.security.PrivateKey
import java.security.Signature
import java.security.spec.ECGenParameterSpec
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
}
