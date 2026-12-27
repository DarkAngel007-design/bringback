package bringback.link

import java.io.ByteArrayOutputStream
import java.io.File
import java.io.InputStream
import java.util.concurrent.TimeUnit
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.tls.HeldCertificate
import org.junit.jupiter.api.Assumptions.assumeTrue

/** The real Mac code, which runs as the program `link-check`. */
internal class RealMac : AutoCloseable {
    private val process: Process
    val key: Fingerprint

    init {
        val program = System.getProperty("mac")
        assumeTrue(program != null, "Set BRINGBACK_LINK_CHECK to test against the real Mac code")
        process = ProcessBuilder(File(program!!).path).redirectError(ProcessBuilder.Redirect.DISCARD).start()
        key = Fingerprint.parse(answer().getValue("fingerprint"))!!
    }

    fun ask(command: String): Map<String, String> {
        process.outputStream.write("$command\n".encodeToByteArray())
        process.outputStream.flush()
        return answer()
    }

    private fun answer() = strictJson.parseToJsonElement(process.inputStream.oneLine()).jsonObject
        .mapValues { it.value.jsonPrimitive.content }

    /** One line, without reading ahead. */
    private fun InputStream.oneLine(): String {
        val line = ByteArrayOutputStream()
        while (true) {
            val next = read()
            if (next < 0 || next == '\n'.code) return line.toByteArray().decodeToString()
            line.write(next)
        }
    }

    override fun close() {
        process.destroyForcibly().waitFor(5, TimeUnit.SECONDS)
    }

    companion object {
        fun phone(): PhoneIdentity {
            val held = HeldCertificate.Builder().commonName("Test phone").ecdsa256().build()
            return PhoneIdentity(held.certificate, held.keyPair.private)
        }
    }
}
