package bringback.link

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

/** What the Mac says by itself on the open line. */
public sealed interface LiveNews {
    /** This phone may come from anywhere, to the Mac with this key in iroh. Or not, if it is null. */
    public data class Anywhere(val id: String?) : LiveNews

    /** The agent's job is at this point. It does not say what the job is. */
    public data class Job(val state: JobState) : LiveNews

    /** Whether the Mac uses this phone, or another one while this one waits. */
    public data class Turn(val isActive: Boolean) : LiveNews

    /** The Mac wants to know how full this phone is, now and whenever that changes, until the line ends. */
    public data object Battery : LiveNews

    /** The person has unpaired on the Mac. */
    public data object Unpaired : LiveNews

    /** The person at the Mac wants to use this phone as a display, or does not any more. */
    public data class Display(val isWanted: Boolean) : LiveNews

    /** The person at the Mac wants to see this screen, or does not any more. */
    public data class Screen(val isWanted: Boolean) : LiveNews

    /** While this phone controls the Mac: whether it shows its lock screen, and whether its displays are black. */
    public data class Control(val isLocked: Boolean, val isCovered: Boolean) : LiveNews

    /** For this phone's screen, while the Mac shows it. */
    public data class Touch(val input: TouchInput) : LiveNews

    public companion object {
        /** Null for anything that this version does not know. */
        internal fun read(text: String): LiveNews? = quietly {
            val message = strictJson.parseToJsonElement(text).jsonObject
            val body = message.getValue("body")
            when (message.getValue("type").jsonPrimitive.content) {
                "anywhere.reply" -> strictJson.decodeFromJsonElement<AnywhereBody>(body).run {
                    if (state == "on") id?.takeIf(key::matches)?.let(::Anywhere) else Anywhere(null)
                }
                "battery.ask" -> Battery.takeIf { body.jsonObject.isEmpty() }
                "job.status" -> Job(strictJson.decodeFromJsonElement<StatusBody>(body).state)
                "pair.end" -> Unpaired.takeIf { LiveMessage.isUnpaired(text) }
                "phone.turn" -> when (strictJson.decodeFromJsonElement<TurnBody>(body).state) {
                    "active" -> Turn(true)
                    "waiting" -> Turn(false)
                    else -> null
                }
                "display.ask" -> Display(strictJson.decodeFromJsonElement<ScreenBody>(body).wanted)
                "control.state" ->
                    strictJson.decodeFromJsonElement<ControlBody>(body).run { Control(locked, curtain) }
                "touch.input" -> strictJson.decodeFromJsonElement<TouchBody>(body).read()?.let(::Touch)
                "screen.ask" -> Screen(strictJson.decodeFromJsonElement<ScreenBody>(body).wanted)
                else -> null
            }
        }
    }
}

@Serializable
private data class ControlBody(val locked: Boolean, val curtain: Boolean)

@Serializable
public enum class JobState {
    @SerialName("queued")
    QUEUED,

    @SerialName("planning")
    PLANNING,

    @SerialName("awaiting_approval")
    AWAITING_APPROVAL,

    @SerialName("running")
    RUNNING,

    @SerialName("checking")
    CHECKING,

    @SerialName("done")
    DONE,

    @SerialName("failed")
    FAILED,

    @SerialName("cancelled")
    CANCELLED
}

/** The agent's job, as the person sees it once the remote is open. */
public data class Job(
    val id: String,
    val state: JobState,
    /** Counted from 1, while it runs. */
    val step: Int?,
    /** Why it stopped. */
    val reason: String?,
    /** What the person asked for, and what the agent wants to do. Null while it still thinks. */
    val plan: Plan?
) {
    public data class Plan(val id: String, val summary: String, val steps: List<String>, val model: Model)

    public data class Model(val name: String, val isCloud: Boolean)

    internal companion object {
        /** Reads the answer to `GET /v1/job`. Null if there is no job. */
        fun read(text: String): Job? = quietly {
            val messages = strictJson.parseToJsonElement(text).jsonObject.getValue("messages") as Iterable<*>
            var job: Job? = null
            for (each in messages) {
                val message = each as JsonObject
                val body: JsonElement = message.getValue("body")
                when (message.getValue("type").jsonPrimitive.content) {
                    "job.status" -> job = strictJson.decodeFromJsonElement<StatusBody>(body).run {
                        Job(message.getValue("job_id").jsonPrimitive.content, state, progress?.step, reason, null)
                    }
                    "plan.review" -> job = job?.copy(
                        plan = strictJson.decodeFromJsonElement<ReviewBody>(body).run {
                            Plan(
                                planId,
                                summary,
                                steps.map {
                                    it.description
                                },
                                Model(model.name, model.kind != "local")
                            )
                        }
                    )
                }
            }
            job
        }
    }
}

private val key = Regex("[0-9a-f]{64}")

private inline fun <T> quietly(read: () -> T): T? = try {
    read()
} catch (_: IllegalArgumentException) {
    null
} catch (_: NoSuchElementException) {
    null
} catch (_: ClassCastException) {
    null
}

@Serializable
private data class AnywhereBody(val state: String, val id: String? = null)

@Serializable
private data class TurnBody(val state: String)

@Serializable
private data class ScreenBody(val wanted: Boolean)

@Serializable
private data class Progress(val step: Int, @SerialName("total_steps") val total: Int)

@Serializable
private data class StatusBody(val state: JobState, val progress: Progress? = null, val reason: String? = null)

@Serializable
private data class StepBody(val tool: String, val description: String)

@Serializable
private data class ModelBody(val kind: String, val name: String)

@Serializable
private data class ReviewBody(
    @SerialName("plan_id") val planId: String,
    val summary: String,
    val steps: List<StepBody>,
    val model: ModelBody
)
