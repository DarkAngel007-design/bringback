package bringback.link

import java.io.IOException
import java.util.concurrent.TimeUnit
import okhttp3.HttpUrl
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody

/** Tells a Mac that this phone is not paired with it any more, when there is no open line to say so. */
public class Goodbye(identity: PhoneIdentity, mac: Fingerprint) {
    private val client = LinkTls.client(identity, mac).newBuilder()
        .connectTimeout(4, TimeUnit.SECONDS)
        .readTimeout(5, TimeUnit.SECONDS)
        .build()

    /** Returns true once the Mac has heard it. */
    public suspend fun say(address: MacAddress): Boolean {
        val url = HttpUrl.Builder().scheme("https").host(address.host).port(address.port).addPathSegments("v1/unpair")
        val body = LiveMessage.Unpaired.encode().toRequestBody(jsonType)
        return try {
            client.ask(Request.Builder().url(url.build()).post(body).build()) == TextSender.TAKEN
        } catch (_: IOException) {
            false
        }
    }
}
