package bringback.app

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import bringback.link.PhoneIdentity
import java.io.IOException
import java.math.BigInteger
import java.security.GeneralSecurityException
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.ProviderException
import java.security.cert.X509Certificate
import java.security.spec.ECGenParameterSpec
import java.util.Date
import javax.security.auth.x500.X500Principal

/**
 * This phone's permanent key. It is made inside the Android Keystore and can never be read, not even by
 * this app. See decision 029.
 */
object KeystoreIdentity {
    private const val PROVIDER = "AndroidKeyStore"
    private const val NAME = "phone-identity"

    /** The key that is there, or a new one on the first start. */
    @Throws(IOException::class)
    fun load(): PhoneIdentity = keyStore { read() }

    private fun read(): PhoneIdentity {
        val store = KeyStore.getInstance(PROVIDER).apply { load(null) }
        if (!store.containsAlias(NAME)) create()
        return PhoneIdentity(store.getCertificate(NAME) as X509Certificate, store.getKey(NAME, null) as PrivateKey)
    }

    private fun create() {
        val day = 24L * 60 * 60 * 1000
        val now = System.currentTimeMillis()
        val spec = KeyGenParameterSpec.Builder(NAME, KeyProperties.PURPOSE_SIGN)
            .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
            // TLS makes the hash itself and asks the Keystore to sign it as it is, which is called NONE.
            .setDigests(KeyProperties.DIGEST_NONE, KeyProperties.DIGEST_SHA256)
            .setCertificateSubject(X500Principal("CN=Bringback phone"))
            .setCertificateSerialNumber(BigInteger.valueOf(now))
            .setCertificateNotBefore(Date(now - day))
            // The other device saves the key and not the certificate, so this date protects nothing.
            .setCertificateNotAfter(Date(now + 36_500 * day))
            .build()
        KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, PROVIDER).run {
            initialize(spec)
            generateKeyPair()
        }
    }
}

/**
 * Android's key store is a service of its own, which may be busy or gone for a moment, and then throws whatever it
 * likes. Everybody who needs a key knows what to do about an [IOException], and nobody about the rest.
 */
internal fun <T> keyStore(ask: () -> T): T = try {
    ask()
} catch (error: GeneralSecurityException) {
    throw IOException("The key store did not answer", error)
} catch (error: ProviderException) {
    throw IOException("The key store did not answer", error)
} catch (error: NullPointerException) {
    throw IOException("The key is gone", error)
} catch (error: IllegalStateException) {
    throw IOException("The key store did not answer", error)
}
