package bringback.link

import java.security.MessageDigest
import java.security.PublicKey
import java.security.cert.Certificate

/**
 * Identifies a device by its public key: the SHA-256 of the key in its standard encoding.
 *
 * This is what the two devices save when they pair. It is safe to show and to log.
 */
public class Fingerprint private constructor(private val hex: String) {
    internal val bytes: ByteArray get() = hex.hexToByteArray()

    override fun equals(other: Any?): Boolean = other is Fingerprint && other.hex == hex

    override fun hashCode(): Int = hex.hashCode()

    /** 64 lowercase hex digits. */
    override fun toString(): String = hex

    public companion object {
        private val pattern = Regex("[0-9a-f]{64}")

        /** Reads what [toString] writes. Anything else gives null. */
        public fun parse(hex: String): Fingerprint? = if (pattern.matches(hex)) Fingerprint(hex) else null

        public fun of(certificate: Certificate): Fingerprint = of(certificate.publicKey)

        public fun of(key: PublicKey): Fingerprint =
            Fingerprint(MessageDigest.getInstance("SHA-256").digest(key.encoded).toHexString())
    }
}
