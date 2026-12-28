package bringback.link

import java.io.IOException
import java.util.Base64
import java.util.UUID
import java.util.concurrent.TimeUnit
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import okhttp3.HttpUrl
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody

/** What the Mac says about the remote. See `protocol/schemas/remote.reply.schema.json`. */
public sealed interface RemoteState {
    /** The Mac has not allowed this phone to be a remote. */
    public data object Off : RemoteState

    /** The person at the Mac said no, or nobody answered. */
    public data object Refused : RemoteState

    /** It opens once [nonce] is signed. */
    public data class Ready(val nonce: String) : RemoteState

    /** It closes after so many [seconds] without a command. Without a [volume], there is none to set. */
    public data class Open(
        val seconds: Int,
        val volume: Int?,
        val isAwake: Boolean,
        /** The Mac shows its lock screen. Said for control only. */
        val isLocked: Boolean = false,
        val watch: Watch = Watch.OFF,
        /** Its displays are black for everybody in the room. Said for control only. */
        val isCovered: Boolean = false,
        /** Null for control, and from a Mac with an older version. */
        val quick: Quick? = null
    ) : RemoteState

    /** What newer Macs can do as well, and how that is right now. */
    public data class Quick(
        /** Whether macOS lets the Mac press its keys for music. */
        val mayPress: Boolean,
        /** Null if its speakers cannot be muted. */
        val isMuted: Boolean?,
        /** From 0 to 100, or null for a Mac without a battery. */
        val battery: Int?,
        val isCharging: Boolean
    )

    /** Whether the Mac watches itself while it is locked. */
    public enum class Watch(internal val word: String) {
        ON("on"),
        OFF("off"),

        /** Its camera has to be allowed at the Mac first. */
        NOT_ALLOWED("not_allowed")
    }

    /** The Mac cannot be reached. */
    public data object Away : RemoteState

    /** The Mac has an older version of the app, without a remote. */
    public data object OldMac : RemoteState
}

public enum class RemoteAction(internal val word: String) {
    STATUS("status"),
    LOCK("lock"),
    AWAKE("awake_on"),
    SLEEP("awake_off"),
    VOLUME("volume"),
    WATCH("guard_on"),
    UNWATCH("guard_off"),
    MUTE("mute_on"),
    UNMUTE("mute_off"),

    /** Also makes a pause. These work with whatever plays on the Mac. */
    PLAY("play"),
    NEXT("next"),
    PREVIOUS("previous"),

    /** The Mac itself goes on. */
    DISPLAY_OFF("display_off"),

    /** For control only. A Mac that this phone has unlocked stays so when it leaves. */
    KEEP_UNLOCKED("keep_unlocked"),

    /** For control only. The displays of the Mac turn black for everybody in the room, and this phone sees all. */
    COVER("curtain_on"),
    UNCOVER("curtain_off"),
    CLOSE("close")
}

/** How it went when the Mac was to be unlocked. See `protocol/schemas/unlock.reply.schema.json`. */
public enum class UnlockResult(internal val word: String) {
    UNLOCKED("unlocked"),

    /** The Mac did not take the password. It must not be sent again by itself. */
    WRONG("wrong"),

    /** Too many wrong ones. Somebody has to unlock it at the Mac. */
    PAUSED("paused"),
    FAILED("failed")
}

/** What the Mac may be opened for. Each has a key of its own on this phone. */
public enum class RemotePurpose(internal val word: String) {
    /** Lock, volume, sleep, and the agent's plans. */
    REMOTE("remote"),

    /** See the screen, move the pointer and type. */
    CONTROL("control")
}

/** Speaks with the paired Mac about being its remote. It holds the key to the open remote, and nothing else. */
public class Remote(
    identity: PhoneIdentity,
    private val mac: Fingerprint,
    private val purpose: RemotePurpose = RemotePurpose.REMOTE,
    private val locate: suspend () -> MacAddress?
) {
    private val client = LinkTls.client(identity, mac).newBuilder()
        .connectTimeout(4, TimeUnit.SECONDS)
        .readTimeout(8, TimeUnit.SECONDS)
        .build()

    /** The person at the Mac gets a minute to answer. */
    private val patient = client.newBuilder().readTimeout(75, TimeUnit.SECONDS).build()

    /** Goes along with everything while it is open. */
    @Volatile
    public var token: String? = null
        private set

    public suspend fun hello(): RemoteState = ask("remote.hello", Nothing())

    /** Asks the person at the Mac to let this phone be a remote. [key] is the public key that opens it. */
    public suspend fun enroll(key: ByteArray): RemoteState = ask("remote.enroll", Enroll(encode(key)), isPatient = true)

    /** What has to be signed for this [nonce], to show that the person has unlocked the remote. */
    public fun proof(nonce: String): ByteArray = "bringback ${purpose.word} 1\n$mac\n$nonce".encodeToByteArray()

    public suspend fun open(nonce: String, signature: ByteArray): RemoteState =
        ask("remote.open", Open(nonce, encode(signature)))

    /** [value] goes with the volume only. */
    public suspend fun command(action: RemoteAction, value: Int? = null): RemoteState {
        val token = token ?: return hello()
        if (action == RemoteAction.CLOSE) this.token = null
        return ask("remote.command", Command(token, action.word, value?.coerceIn(0, 100)))
    }

    /** What the agent is doing. Null if there is nothing, or if the remote is not open. */
    public suspend fun job(): Job? = Job.read(atDesk { get() } ?: return null)

    /** Answers exactly the plan that the person has seen. Returns the job as it is now, or null if that failed. */
    public suspend fun decide(job: Job, isApproved: Boolean): Job? {
        val plan = job.plan ?: return null
        val body = Decision(plan.id, if (isApproved) "approve" else "reject")
        val message = json.encodeToString(JobMessage(1, "plan.decision", "msg_${UUID.randomUUID()}", job.id, body))
        return Job.read(atDesk { post(message.toRequestBody(jsonType)) } ?: return null)
    }

    /** Lets the Mac type [password] at its lock screen. Null if there is no answer, or if this is not open. */
    public suspend fun unlock(password: String): UnlockResult? {
        val token = token ?: return null
        val address = locate() ?: return null
        val url = HttpUrl.Builder().scheme("https").host(address.host).port(address.port).addPathSegments("v1/unlock")
        val message = json.encodeToString(Message(1, "unlock.ask", "msg_${UUID.randomUUID()}", Password(password)))
        val request = Request.Builder().url(url.build()).header("Control-Token", token)
            .post(message.toRequestBody(jsonType)).build()
        return try {
            // It has to wake its screen, type, and wait for macOS.
            val answer = strictJson.decodeFromString<Message<Unlocked>>(patient.ask(request))
            UnlockResult.entries.find { it.word == answer.body.result && answer.type == "unlock.reply" }
        } catch (_: IOException) {
            null
        } catch (_: IllegalArgumentException) {
            null
        }
    }

    private suspend fun atDesk(question: Request.Builder.() -> Unit): String? {
        val token = token ?: return null
        val address = locate() ?: return null
        val url = HttpUrl.Builder().scheme("https").host(address.host).port(address.port).addPathSegments("v1/job")
        val request = Request.Builder().url(url.build()).header("Remote-Token", token).apply(question).build()
        return try {
            client.ask(request)
        } catch (_: IOException) {
            null
        }
    }

    private suspend inline fun <reified T> ask(type: String, body: T, isPatient: Boolean = false): RemoteState {
        val address = locate() ?: return RemoteState.Away
        val url = HttpUrl.Builder().scheme("https").host(address.host).port(address.port)
            .addPathSegments("v1/${purpose.word}")
        val message = json.encodeToString(Message(1, type, "msg_${UUID.randomUUID()}", body))
        // Says that this phone knows about [RemoteState.Quick]. The Mac would not send it otherwise.
        val request = Request.Builder().url(url.build()).header("Remote", "2").post(message.toRequestBody(jsonType))
            .build()
        val answer = try {
            (if (isPatient) patient else client).ask(request)
        } catch (_: IOException) {
            return RemoteState.Away
        }
        return read(answer) ?: RemoteState.OldMac
    }

    private fun read(text: String): RemoteState? {
        val message = try {
            strictJson.decodeFromString<Message<Reply>>(text)
        } catch (_: IllegalArgumentException) {
            return null
        }
        val body = message.body
        if (message.v != 1 || message.type != "remote.reply") return null
        body.token?.let { token = it }
        if (body.state != "open") token = null
        return when (body.state) {
            "off" -> RemoteState.Off
            "refused" -> RemoteState.Refused
            "ready" -> body.nonce?.takeIf(hex::matches)?.let(RemoteState::Ready)
            "open" -> if (body.seconds == null || body.awake == null) {
                null
            } else {
                val watch = RemoteState.Watch.entries.find { it.word == body.guard } ?: RemoteState.Watch.OFF
                RemoteState.Open(
                    body.seconds,
                    body.volume?.coerceIn(0, 100),
                    body.awake,
                    body.locked == true,
                    watch,
                    body.curtain == true,
                    body.media?.let {
                        val battery = body.battery?.coerceIn(0, 100)
                        RemoteState.Quick(it == "on", body.muted, battery, body.charging == true)
                    }
                )
            }
            else -> null
        }
    }

    private fun encode(bytes: ByteArray) = Base64.getEncoder().encodeToString(bytes)

    @Serializable
    private data class Message<T>(val v: Int, val type: String, val id: String, val body: T)

    @Serializable
    private data class JobMessage(
        val v: Int,
        val type: String,
        val id: String,
        @SerialName("job_id") val job: String,
        val body: Decision
    )

    @Serializable
    private data class Decision(@SerialName("plan_id") val plan: String, val decision: String)

    @Serializable
    private class Nothing

    @Serializable
    private data class Enroll(val key: String)

    @Serializable
    private data class Open(val nonce: String, val signature: String)

    @Serializable
    private data class Command(val token: String, val action: String, val value: Int? = null)

    @Serializable
    private data class Reply(
        val state: String,
        val nonce: String? = null,
        val token: String? = null,
        val seconds: Int? = null,
        val volume: Int? = null,
        val awake: Boolean? = null,
        val locked: Boolean? = null,
        val guard: String? = null,
        val curtain: Boolean? = null,
        val media: String? = null,
        val muted: Boolean? = null,
        val battery: Int? = null,
        val charging: Boolean? = null
    )

    @Serializable
    private class Password(val password: String)

    @Serializable
    private data class Unlocked(val result: String)

    private companion object {
        val json = Json(strictJson) { explicitNulls = false }
        val hex = Regex("[0-9a-f]{64}")
    }
}
