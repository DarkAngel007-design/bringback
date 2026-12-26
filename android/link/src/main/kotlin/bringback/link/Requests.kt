package bringback.link

import java.io.IOException
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.suspendCancellableCoroutine
import okhttp3.Call
import okhttp3.Callback
import okhttp3.MediaType
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response

internal val jsonType: MediaType = "application/json".toMediaType()

private const val LONGEST_ANSWER = 32_768L

/** Sends one request and returns the text of the answer. Cancelling hangs up at once. */
internal suspend fun OkHttpClient.ask(request: Request): String = suspendCancellableCoroutine { waiting ->
    val call = newCall(request)
    waiting.invokeOnCancellation { call.cancel() }
    call.enqueue(
        object : Callback {
            override fun onFailure(call: Call, e: IOException) = waiting.resumeWithException(e)

            override fun onResponse(call: Call, response: Response) =
                waiting.resumeWith(runCatching { response.use(::shortText) })
        }
    )
}

/** The Mac's answers are short. This never reads more than that from the network. */
private fun shortText(response: Response): String {
    val source = response.body.source()
    source.request(LONGEST_ANSWER + 1)
    if (source.buffer.size > LONGEST_ANSWER) throw IOException("The answer is too long")
    return source.buffer.readUtf8()
}

/** Whether the other side did not have the key we expect. */
internal fun Throwable.isWrongDevice(): Boolean =
    generateSequence(this) { it.cause }.take(8).any { it is WrongDeviceException }
