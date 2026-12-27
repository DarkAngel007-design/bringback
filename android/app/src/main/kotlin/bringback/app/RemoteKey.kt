package bringback.app

import android.app.KeyguardManager
import android.content.Context
import android.hardware.biometrics.BiometricManager.Authenticators.BIOMETRIC_STRONG
import android.hardware.biometrics.BiometricManager.Authenticators.DEVICE_CREDENTIAL
import android.hardware.biometrics.BiometricPrompt
import android.os.CancellationSignal
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Log
import java.security.GeneralSecurityException
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.Signature
import java.security.spec.ECGenParameterSpec
import kotlin.coroutines.resume
import kotlinx.coroutines.suspendCancellableCoroutine

/**
 * The key that opens the remote. It is made inside the Android Keystore, which uses it only once for
 * each time that the person shows a finger or enters the PIN. This app cannot get around that.
 */
class RemoteKey(private val context: Context) {
    private val store get() = KeyStore.getInstance(PROVIDER).apply { load(null) }

    /** Without a screen lock, there is nothing to unlock the remote with. */
    val hasScreenLock: Boolean get() = context.getSystemService(KeyguardManager::class.java).isDeviceSecure

    /** The public half of the key that is there, or of a new one. */
    fun load(): ByteArray = (store.getCertificate(NAME) ?: create()).publicKey.encoded

    fun forget() = store.deleteEntry(NAME)

    /** Asks the person to unlock, and then signs. Null if they did not, or if the key is gone. */
    suspend fun sign(bytes: ByteArray): ByteArray? {
        val signature = try {
            val key = store.getKey(NAME, null) as? PrivateKey ?: return null
            Signature.getInstance("SHA256withECDSA").apply { initSign(key) }
        } catch (error: GeneralSecurityException) {
            // The screen lock was removed at some time, and the key went with it.
            Log.w("Remote", "The key of the remote does not work any more", error)
            forget()
            return null
        }
        return unlock(signature)?.run {
            update(bytes)
            sign()
        }
    }

    private suspend fun unlock(signature: Signature): Signature? = suspendCancellableCoroutine { waiting ->
        val cancel = CancellationSignal()
        waiting.invokeOnCancellation { cancel.cancel() }
        val callback = object : BiometricPrompt.AuthenticationCallback() {
            override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) {
                if (waiting.isActive) waiting.resume(result.cryptoObject?.signature)
            }

            override fun onAuthenticationError(code: Int, message: CharSequence) {
                if (waiting.isActive) waiting.resume(null)
            }
        }
        BiometricPrompt.Builder(context)
            .setTitle(context.getString(R.string.remote_unlock))
            .setSubtitle(context.getString(R.string.remote_unlock_text))
            .setAllowedAuthenticators(BIOMETRIC_STRONG or DEVICE_CREDENTIAL)
            .build()
            .authenticate(BiometricPrompt.CryptoObject(signature), cancel, context.mainExecutor, callback)
    }

    private fun create() = KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, PROVIDER).run {
        initialize(
            KeyGenParameterSpec.Builder(NAME, KeyProperties.PURPOSE_SIGN)
                .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
                .setDigests(KeyProperties.DIGEST_SHA256)
                .setUserAuthenticationRequired(true)
                // Zero seconds: each use needs its own finger or PIN.
                .setUserAuthenticationParameters(
                    0,
                    KeyProperties.AUTH_BIOMETRIC_STRONG or KeyProperties.AUTH_DEVICE_CREDENTIAL
                )
                .build()
        )
        generateKeyPair()
        store.getCertificate(NAME)
    }

    private companion object {
        const val PROVIDER = "AndroidKeyStore"
        const val NAME = "remote"
    }
}
