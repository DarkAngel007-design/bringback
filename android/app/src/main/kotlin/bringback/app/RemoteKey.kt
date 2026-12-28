package bringback.app

import android.app.KeyguardManager
import android.content.Context
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricManager.Authenticators.BIOMETRIC_STRONG
import android.hardware.biometrics.BiometricPrompt
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.util.Log
import bringback.link.RemotePurpose
import java.io.IOException
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.Signature
import java.security.spec.ECGenParameterSpec

/**
 * The key that opens the remote, or the control of the Mac. It is made inside the Android Keystore, which
 * uses it only once for each time that the person shows a finger. For the remote, the PIN works as well.
 * This app cannot get around that.
 */
class RemoteKey(private val context: Context, private val purpose: RemotePurpose = RemotePurpose.REMOTE) {
    private val name = if (purpose == RemotePurpose.REMOTE) "remote" else "control"
    private val needsFinger = purpose == RemotePurpose.CONTROL && !BuildConfig.IS_FOR_VIRTUAL_PHONE

    private val store get() = KeyStore.getInstance(PROVIDER).apply { load(null) }

    /** Without a screen lock, there is nothing to unlock the remote with. */
    val hasScreenLock: Boolean
        get() = context.getSystemService(KeyguardManager::class.java).isDeviceSecure &&
            (!needsFinger || hasFinger)

    private val hasFinger: Boolean
        get() = context.getSystemService(BiometricManager::class.java).canAuthenticate(BIOMETRIC_STRONG) ==
            BiometricManager.BIOMETRIC_SUCCESS

    /** The public half of the key that is there, or of a new one. */
    @Throws(IOException::class)
    fun load(): ByteArray = keyStore { (store.getCertificate(name) ?: create()).publicKey.encoded }

    fun forget() = try {
        keyStore { store.deleteEntry(name) }
    } catch (error: IOException) {
        Log.w("Remote", "Could not remove the key of the remote", error)
    }

    /** Asks the person to unlock, and then signs. Null if they did not, or if the key is gone. */
    suspend fun sign(bytes: ByteArray): ByteArray? {
        val signature = try {
            keyStore {
                (store.getKey(name, null) as? PrivateKey)?.let { key ->
                    Signature.getInstance("SHA256withECDSA").apply { initSign(key) }
                }
            } ?: return null
        } catch (error: IOException) {
            Log.w("Remote", "The key of the remote cannot be used", error)
            // The screen lock was removed at some time, and the key went with it. After any other trouble, it stays.
            if (error.cause is KeyPermanentlyInvalidatedException) forget()
            return null
        }
        val title = if (needsFinger) R.string.control_open else R.string.remote_unlock
        val open = FingerQuestion(context, title, R.string.remote_unlock_text, needsFinger)
            .ask(BiometricPrompt.CryptoObject(signature))?.signature ?: return null
        return try {
            keyStore {
                open.update(bytes)
                open.sign()
            }
        } catch (error: IOException) {
            Log.w("Remote", "The key did not sign", error)
            null
        }
    }

    private fun create() = KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, PROVIDER).run {
        initialize(
            KeyGenParameterSpec.Builder(name, KeyProperties.PURPOSE_SIGN)
                .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
                .setDigests(KeyProperties.DIGEST_SHA256)
                .setUserAuthenticationRequired(true)
                // Zero seconds: each use needs its own finger or PIN.
                .setUserAuthenticationParameters(
                    0,
                    if (needsFinger) {
                        KeyProperties.AUTH_BIOMETRIC_STRONG
                    } else {
                        KeyProperties.AUTH_BIOMETRIC_STRONG or KeyProperties.AUTH_DEVICE_CREDENTIAL
                    }
                )
                .build()
        )
        generateKeyPair()
        store.getCertificate(name)
    }

    private companion object {
        const val PROVIDER = "AndroidKeyStore"
    }
}
