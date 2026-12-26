package bringback.app

import android.util.AtomicFile
import bringback.link.Fingerprint
import java.io.File
import java.io.FileNotFoundException
import java.io.IOException

/** The Mac this phone trusts, and the address where it was last. */
data class PairedMac(val key: Fingerprint, val host: String)

/**
 * Remembers the one paired Mac in a file that only this app can read, and that is never backed up.
 *
 * The file holds no secret. But whoever could change it could put another Mac in place of the real one.
 */
class PairedMacStore(file: File) {
    private val file = AtomicFile(file)

    @Throws(IOException::class)
    fun load(): PairedMac? {
        val lines = try {
            file.readFully().decodeToString().lines()
        } catch (_: FileNotFoundException) {
            return null
        }
        val key = lines.getOrNull(0)?.let(Fingerprint::parse)
        val host = lines.getOrNull(1)
        if (key == null || host.isNullOrBlank()) throw IOException("The saved Mac is damaged")
        return PairedMac(key, host)
    }

    @Throws(IOException::class)
    fun save(mac: PairedMac) {
        val stream = file.startWrite()
        try {
            stream.write("${mac.key}\n${mac.host}\n".encodeToByteArray())
            file.finishWrite(stream)
        } catch (error: IOException) {
            file.failWrite(stream)
            throw error
        }
    }

    fun forget() = file.delete()
}
