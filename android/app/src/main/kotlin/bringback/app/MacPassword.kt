package bringback.app

import android.content.Context
import android.hardware.biometrics.BiometricPrompt
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import android.util.Log
import bringback.link.Fingerprint
import java.io.File
import java.io.IOException
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * The password of the Mac, encrypted with a key that never leaves the Android Keystore. Each use needs a finger,
 * and the key stops working when somebody adds a finger to this phone. The Mac never saves it. See decision 060.
 */
class MacPassword(private val context: Context) {
    private val file = AtomicFile(File(context.filesDir, "mac-password"))
    private val needsFinger = !BuildConfig.IS_FOR_VIRTUAL_PHONE
    private val store get() = KeyStore.getInstance(PROVIDER).apply { load(null) }

    val isSaved: Boolean get() = file.baseFile.exists()

    /** Null if the person did not show a finger, or if it cannot be read any more. Then [isSaved] is false. */
    suspend fun read(mac: Fingerprint): String? {
        val cipher = try {
            val saved = file.readFully()
            keyStore {
                val key = store.getKey(NAME, null) as? SecretKey ?: throw IOException("The key is gone")
                Cipher.getInstance(CIPHER).apply {
                    init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(TAG, saved, 0, START))
                } to saved.copyOfRange(START, saved.size)
            }
        } catch (error: IOException) {
            return unreadable(error)
        } catch (error: IllegalArgumentException) {
            return unreadable(error)
        }
        val open = ask(cipher.first, R.string.unlock_mac, R.string.unlock_finger) ?: return null
        return try {
            // Encrypted for this Mac, so that no other one ever gets it.
            keyStore {
                open.updateAAD(mac.toString().encodeToByteArray())
                open.doFinal(cipher.second).decodeToString()
            }
        } catch (error: IOException) {
            unreadable(error)
        }
    }

    /** Asks for a finger, and returns false if it was not saved. */
    suspend fun keep(password: String, mac: Fingerprint): Boolean {
        forget()
        return try {
            val cipher = keyStore { Cipher.getInstance(CIPHER).apply { init(Cipher.ENCRYPT_MODE, newKey()) } }
            val open = ask(cipher, R.string.unlock_keep, R.string.unlock_keep_text) ?: return false
            val hidden = keyStore {
                open.updateAAD(mac.toString().encodeToByteArray())
                open.iv + open.doFinal(password.encodeToByteArray())
            }
            write(hidden)
            true
        } catch (error: IOException) {
            unreadable(error)
            false
        }
    }

    fun forget() {
        file.delete()
        try {
            keyStore { store.deleteEntry(NAME) }
        } catch (error: IOException) {
            // Without the file, there is nothing left that it could open.
            Log.w("Unlock", "Could not remove the key of the password", error)
        }
    }

    private suspend fun ask(cipher: Cipher, title: Int, text: Int): Cipher? =
        FingerQuestion(context, title, text, needsFinger).ask(BiometricPrompt.CryptoObject(cipher))?.cipher

    private fun write(bytes: ByteArray) {
        val stream = file.startWrite()
        try {
            stream.write(bytes)
            file.finishWrite(stream)
        } catch (error: IOException) {
            file.failWrite(stream)
            throw error
        }
    }

    /** Says why, but nothing of what was in it. */
    private fun unreadable(error: Exception): String? {
        Log.w("Unlock", "The saved password cannot be used: ${error.javaClass.simpleName}")
        forget()
        return null
    }

    private fun newKey(): SecretKey = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, PROVIDER).run {
        val finger = KeyProperties.AUTH_BIOMETRIC_STRONG
        init(
            KeyGenParameterSpec.Builder(NAME, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .setUserAuthenticationRequired(true)
                .setInvalidatedByBiometricEnrollment(true)
                // Zero seconds: each use needs its own finger.
                .setUserAuthenticationParameters(
                    0,
                    if (needsFinger) finger else finger or KeyProperties.AUTH_DEVICE_CREDENTIAL
                )
                .build()
        )
        generateKey()
    }

    private companion object {
        const val PROVIDER = "AndroidKeyStore"
        const val NAME = "mac-password"
        const val CIPHER = "AES/GCM/NoPadding"

        /** In bits. */
        const val TAG = 128

        /** The first bytes are new for each password, and no secret. */
        const val START = 12
    }
}
