package bringback.app

import android.content.Context
import android.hardware.biometrics.BiometricManager.Authenticators.BIOMETRIC_STRONG
import android.hardware.biometrics.BiometricManager.Authenticators.DEVICE_CREDENTIAL
import android.hardware.biometrics.BiometricPrompt
import android.os.CancellationSignal
import kotlin.coroutines.resume
import kotlinx.coroutines.suspendCancellableCoroutine

/** Android's own question for a finger. Unless [needsFinger], the PIN works as well. */
class FingerQuestion(
    private val context: Context,
    private val title: Int,
    private val text: Int,
    private val needsFinger: Boolean
) {
    /** Returns [what] once it may be used, and only once. Null if the person did not unlock it. */
    suspend fun ask(what: BiometricPrompt.CryptoObject): BiometricPrompt.CryptoObject? =
        suspendCancellableCoroutine { waiting ->
            val cancel = CancellationSignal()
            waiting.invokeOnCancellation { cancel.cancel() }
            val callback = object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) {
                    if (waiting.isActive) waiting.resume(result.cryptoObject)
                }

                override fun onAuthenticationError(code: Int, message: CharSequence) {
                    if (waiting.isActive) waiting.resume(null)
                }
            }
            BiometricPrompt.Builder(context)
                .setTitle(context.getString(title))
                .setSubtitle(context.getString(text))
                .setAllowedAuthenticators(
                    if (needsFinger) BIOMETRIC_STRONG else BIOMETRIC_STRONG or DEVICE_CREDENTIAL
                )
                .apply {
                    // Android wants this button whenever the PIN is not offered.
                    if (needsFinger) {
                        setNegativeButton(context.getString(R.string.cancel), context.mainExecutor) { _, _ ->
                            if (waiting.isActive) waiting.resume(null)
                        }
                    }
                }
                .build()
                .authenticate(what, cancel, context.mainExecutor, callback)
        }
}
