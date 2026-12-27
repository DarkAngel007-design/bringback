package bringback.link

import java.security.KeyPairGenerator
import java.security.PrivateKey
import java.security.Signature
import java.security.spec.ECGenParameterSpec
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertIs
import kotlinx.coroutines.runBlocking
import org.junit.jupiter.api.Timeout

/** Against the real Mac code. */
@Timeout(60)
class RemoteTest {
    private val phone = RealMac.phone()
    private val keys = KeyPairGenerator.getInstance("EC").run {
        initialize(ECGenParameterSpec("secp256r1"))
        generateKeyPair()
    }

    private fun PrivateKey.sign(bytes: ByteArray) = Signature.getInstance("SHA256withECDSA").run {
        initSign(this@sign)
        update(bytes)
        sign()
    }

    private fun with(block: suspend (RealMac, Remote) -> Unit) = RealMac().use { mac ->
        mac.ask("trust ${phone.fingerprint}")
        val port = mac.ask("serve").getValue("port").toInt()
        runBlocking { block(mac, Remote(phone, mac.key) { MacAddress("127.0.0.1", port) }) }
    }

    @Test
    fun `the person allows it, unlocks it, and it obeys`() = with { mac, remote ->
        assertEquals(RemoteState.Off, remote.hello())
        val ready = assertIs<RemoteState.Ready>(remote.enroll(keys.public.encoded))
        val opened = remote.open(ready.nonce, keys.private.sign(remote.proof(ready.nonce)))
        assertEquals(RemoteState.Open(120, 30, false), opened)
        assertEquals(listOf("open", "status"), List(2) { mac.ask("remote")["did"] })
        assertEquals(RemoteState.Open(120, 65, false), remote.command(RemoteAction.VOLUME, 65))
        assertEquals(RemoteState.Open(120, 30, true), remote.command(RemoteAction.AWAKE))
        assertIs<RemoteState.Open>(remote.command(RemoteAction.LOCK))
        assertEquals(
            listOf("open", "volume(65)", "open", "awake(true)", "open", "lock"),
            List(6) { mac.ask("remote")["did"] }
        )
        assertIs<RemoteState.Ready>(remote.command(RemoteAction.CLOSE))
        // It is closed, so this only asks again.
        assertIs<RemoteState.Ready>(remote.command(RemoteAction.LOCK))
        assertEquals("closed", mac.ask("remote")["did"])
    }

    @Test
    fun `without the right signature it stays closed`() = with { mac, remote ->
        val ready = assertIs<RemoteState.Ready>(remote.enroll(keys.public.encoded))
        val wrong = RealMac.phone().privateKey.sign(remote.proof(ready.nonce))
        val again = assertIs<RemoteState.Ready>(remote.open(ready.nonce, wrong))
        assertIs<RemoteState.Ready>(remote.open(again.nonce, keys.private.sign("something else".encodeToByteArray())))
        mac.ask("remote-off")
        assertEquals(RemoteState.Off, remote.hello())
    }

    @Test
    fun `the person at the Mac can say no`() = with { mac, remote ->
        mac.ask("remote no")
        assertEquals(RemoteState.Refused, remote.enroll(keys.public.encoded))
        assertEquals(RemoteState.Off, remote.hello())
    }
}
