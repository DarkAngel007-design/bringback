package bringback.link

import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.suspendCancellableCoroutine
import okhttp3.Call
import okhttp3.Callback
import okhttp3.HttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response

/** Why pairing did not work. */
public sealed class PairingException(message: String) : Exception(message) {
    /** The Mac said no, in words for the person. */
    public class Refused(override val message: String, public val nextStep: String) : PairingException(message)

    /** None of the Mac's addresses answered. */
    public class Unreachable : PairingException("The Mac did not answer")

    /** Something answered at the Mac's address, but it does not have the Mac's key. */
    public class WrongMac : PairingException("Another device answered")

    /** The connection was lost while waiting for the person. */
    public class Interrupted : PairingException("The connection was lost")
}

/** Pairs this phone with the Mac whose QR code was scanned. See decisions 024 and 030. */
public class PairingClient(private val identity: PhoneIdentity, deviceName: String) {
    private val name = safeDeviceName(deviceName)

    /** The Mac accepted the secret. Show [code], then [wait] for the person at the Mac. */
    public class Attempt internal constructor(
        public val code: String,
        /** The address that worked, to try first next time. */
        public val host: String,
        internal val offer: PairingOffer,
        internal val client: OkHttpClient
    )

    /**
     * Sends the secret, but only to the Mac that the code names. A code to compare exists only after
     * the Mac has accepted the secret, so nobody can compare digits for a Mac that said no.
     */
    public suspend fun start(offer: PairingOffer): Attempt {
        val client = LinkTls.client(identity, offer.mac).newBuilder()
            .connectTimeout(4, TimeUnit.SECONDS)
            .readTimeout(10, TimeUnit.SECONDS)
            .writeTimeout(10, TimeUnit.SECONDS)
            .build()
        val body = strictJson.encodeToString(PairRequest(v = 1, secret = offer.secret, name = name))
        var isWrongMac = false
        for (host in offer.hosts) {
            val request = Request.Builder().url(url(host, offer.port)).post(body.toRequestBody(json)).build()
            val reply = try {
                ask(client, request)
            } catch (error: IOException) {
                // Another device may have taken over one of the addresses. The Mac may be at the next.
                isWrongMac = isWrongMac || error.isWrongDevice()
                continue
            }
            if (reply.state != PairReply.State.COMPARE) throw refusal(reply)
            return Attempt(offer.code(identity.fingerprint), host, offer, client)
        }
        throw if (isWrongMac) PairingException.WrongMac() else PairingException.Unreachable()
    }

    /** Returns when the person has clicked They Match on the Mac. Only then may the Mac's key be saved. */
    public suspend fun wait(attempt: Attempt) {
        // The person has two minutes, and the Mac answers at the latest when they are over.
        val patient = attempt.client.newBuilder().readTimeout(150, TimeUnit.SECONDS).build()
        val request = Request.Builder().url(url(attempt.host, attempt.offer.port)).build()
        val reply = try {
            ask(patient, request)
        } catch (error: IOException) {
            throw if (error.isWrongDevice()) PairingException.WrongMac() else PairingException.Interrupted()
        }
        if (reply.state != PairReply.State.PAIRED) throw refusal(reply)
    }

    private fun refusal(reply: PairReply): PairingException = if (reply.message != null && reply.nextStep != null) {
        PairingException.Refused(reply.message, reply.nextStep)
    } else {
        PairingException.Interrupted()
    }

    /** Cancelling hangs up at once, so the Mac notices when the person leaves the screen. */
    private suspend fun ask(client: OkHttpClient, request: Request): PairReply =
        suspendCancellableCoroutine { waiting ->
            val call = client.newCall(request)
            waiting.invokeOnCancellation { call.cancel() }
            call.enqueue(
                object : Callback {
                    override fun onFailure(call: Call, e: IOException) = waiting.resumeWithException(e)

                    override fun onResponse(call: Call, response: Response) =
                        waiting.resumeWith(runCatching { response.use(::read) })
                }
            )
        }

    /** The Mac's answers are short. This never reads more than that from the network. */
    private fun read(response: Response): PairReply {
        val source = response.body.source()
        source.request(LONGEST_ANSWER + 1)
        if (source.buffer.size > LONGEST_ANSWER) throw IOException("The answer is too long")
        return PairReply.read(source.buffer.readUtf8()) ?: throw IOException("The answer makes no sense")
    }

    private companion object {
        const val LONGEST_ANSWER = 32_768L
        val json = "application/json".toMediaType()

        fun url(host: String, port: Int): HttpUrl =
            HttpUrl.Builder().scheme("https").host(host).port(port).addPathSegments("v1/pair").build()

        fun Throwable.isWrongDevice(): Boolean =
            generateSequence(this) { it.cause }.take(8).any { it is WrongDeviceException }
    }
}
