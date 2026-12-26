package bringback.link

import java.io.IOException
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.net.SocketTimeoutException
import java.nio.BufferUnderflowException
import java.nio.ByteBuffer
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runInterruptible

/**
 * Asks one address whether the paired Mac is there, and on which port it listens.
 *
 * Normally a phone finds the Mac by asking everyone on the Wi-Fi at once. Some networks do not pass that
 * on. macOS answers the same question when it is asked directly, so this works there too. It is the
 * standard question of Bonjour (RFC 6762), so the Mac app needs nothing for it. See decision 046.
 *
 * The answer is only a hint about where to connect. The secure link then checks the Mac's whole key.
 */
public object MacQuestion {
    private const val PORT = 5353
    private const val TRIES = 3
    private const val PATIENCE_MS = 700
    private const val HINT_LENGTH = 16

    private const val POINTER = 12
    private const val TEXT = 16
    private const val SERVICE = 33

    /** The Mac's address and port, or null if there is no answer from it. */
    public suspend fun ask(host: String, mac: Fingerprint): MacAddress? = runInterruptible(Dispatchers.IO) {
        try {
            DatagramSocket().use { socket ->
                socket.soTimeout = PATIENCE_MS
                socket.connect(InetAddress.getByName(host), PORT)
                repeat(TRIES) {
                    socket.send(DatagramPacket(question, question.size))
                    val answer = DatagramPacket(ByteArray(9000), 9000)
                    try {
                        socket.receive(answer)
                        // Something answered. If our Mac app is not among it, asking at once again would not help.
                        val port = port(answer.data.copyOf(answer.length), mac)
                        return@runInterruptible port?.let { MacAddress(host, it) }
                    } catch (_: SocketTimeoutException) {
                        // Wi-Fi loses such small messages now and then.
                    }
                }
            }
            null
        } catch (_: IOException) {
            null
        }
    }

    /** "Which `_bringback._tcp` services do you know? Answer only me." */
    private val question: ByteArray = ByteBuffer.allocate(64).run {
        putShort(1).putShort(0).putShort(1).putShort(0).putShort(0).putShort(0)
        for (part in listOf("_bringback", "_tcp", "local")) put(part.length.toByte()).put(part.encodeToByteArray())
        put(0).putShort(POINTER.toShort()).putShort(0x8001.toShort())
        array().copyOf(position())
    }

    /** Finds the port of the service that carries the first digits of this Mac's key. Null if it is not there. */
    internal fun port(answer: ByteArray, mac: Fingerprint): Int? = try {
        val ports = mutableMapOf<String, Int>()
        var name: String? = null
        val message = ByteBuffer.wrap(answer)
        message.position(4)
        val questions = message.short.toInt()
        val records = message.short + message.short + message.short
        repeat(questions) {
            message.name()
            message.position(message.position() + 4)
        }
        repeat(records) {
            val owner = message.name()
            val type = message.short.toInt()
            message.position(message.position() + 6)
            val end = (message.short.toInt() and 0xFFFF).let { message.position() + it }
            when (type) {
                // Priority and weight come before the port.
                SERVICE -> ports[owner] = message.getShort(message.position() + 4).toInt() and 0xFFFF
                TEXT -> if ("id=${mac.toString().take(HINT_LENGTH)}" in message.texts(end)) name = owner
            }
            message.position(end)
        }
        name?.let(ports::get)?.takeIf { it > 0 }
    } catch (_: BufferUnderflowException) {
        null
    } catch (_: IllegalArgumentException) {
        null
    } catch (_: IndexOutOfBoundsException) {
        null
    }

    private fun ByteBuffer.texts(end: Int): List<String> = buildList {
        while (position() < end) add(ByteArray(get().toInt() and 0xFF).also(::get).decodeToString())
    }

    /** Names are shortened by pointing at an earlier place in the same message. */
    private fun ByteBuffer.name(): String {
        val parts = mutableListOf<String>()
        var back = -1
        var jumps = 0
        while (true) {
            val length = get().toInt() and 0xFF
            if (length == 0) break
            if (length >= 0xC0) {
                val target = (length and 0x3F shl 8) or (get().toInt() and 0xFF)
                if (back < 0) back = position()
                // A broken message could point in a circle.
                require(++jumps < 20)
                position(target)
            } else {
                parts += ByteArray(length).also(::get).decodeToString()
            }
        }
        if (back >= 0) position(back)
        return parts.joinToString(".")
    }
}
