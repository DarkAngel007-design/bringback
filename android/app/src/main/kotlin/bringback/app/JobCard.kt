package bringback.app

import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import bringback.link.Job
import bringback.link.JobState

/** What the agent on the Mac wants to do or is doing. [decide] answers a plan that waits. */
@Composable
fun JobCard(job: Job, decide: (Boolean) -> Unit) {
    val plan = job.plan
    Panel(Modifier.fillMaxWidth().animateContentSize()) {
        Column(Modifier.padding(18.dp), Arrangement.spacedBy(8.dp)) {
            Text(
                stringResource(job.state.title()),
                Modifier.semantics { liveRegion = LiveRegionMode.Polite },
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                style = MaterialTheme.typography.bodyMedium
            )
            Text(
                plan?.summary ?: stringResource(R.string.job_thinking),
                style = MaterialTheme.typography.titleLarge,
                maxLines = 3,
                overflow = TextOverflow.Ellipsis
            )
            when (job.state) {
                JobState.AWAITING_APPROVAL -> if (plan != null) Question(plan, decide)
                JobState.RUNNING, JobState.CHECKING -> if (plan != null) Progress(plan, job.step ?: 1)
                JobState.FAILED -> job.reason?.let { Text(it, style = MaterialTheme.typography.bodyMedium) }
                JobState.DONE -> Text(
                    stringResource(R.string.job_result, stringResource(R.string.app_name)),
                    style = MaterialTheme.typography.bodyMedium
                )
                else -> Unit
            }
        }
    }
}

private fun JobState.title() = when (this) {
    JobState.QUEUED, JobState.PLANNING -> R.string.job_planning
    JobState.AWAITING_APPROVAL -> R.string.job_waiting
    JobState.RUNNING, JobState.CHECKING -> R.string.job_running
    JobState.DONE -> R.string.job_over
    JobState.FAILED, JobState.CANCELLED -> R.string.job_stopped
}

@Composable
private fun Question(plan: Job.Plan, decide: (Boolean) -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        plan.steps.forEachIndexed { index, step ->
            Text(stringResource(R.string.job_step, index + 1, step), style = MaterialTheme.typography.bodyLarge)
        }
    }
    Text(
        stringResource(if (plan.model.isCloud) R.string.job_cloud else R.string.job_local, plan.model.name),
        style = MaterialTheme.typography.bodyMedium,
        color = if (plan.model.isCloud) {
            MaterialTheme.colorScheme.error
        } else {
            MaterialTheme.colorScheme.onSurfaceVariant
        }
    )
    Row(Modifier.padding(top = 6.dp), Arrangement.spacedBy(10.dp)) {
        Box(Modifier.weight(1.4f)) { BigButton(stringResource(R.string.job_approve)) { decide(true) } }
        Box(Modifier.weight(1f)) { QuietButton(stringResource(R.string.job_reject)) { decide(false) } }
    }
}

@Composable
private fun Progress(plan: Job.Plan, step: Int) {
    val total = plan.steps.size
    val now = step.coerceIn(1, total)
    // The step that runs counts as half done, so that something moves from the start.
    val share = (now - 0.5f) / total
    Box(
        Modifier.fillMaxWidth().padding(vertical = 4.dp).height(8.dp).clip(CircleShape)
            .background(MaterialTheme.colorScheme.onSurface.copy(alpha = 0.16f))
    ) {
        Box(Modifier.fillMaxWidth(share).height(8.dp).clip(CircleShape).background(MaterialTheme.berry.wave))
    }
    Text(
        stringResource(R.string.job_progress, now, total, plan.steps[now - 1]),
        style = MaterialTheme.typography.bodyMedium,
        color = MaterialTheme.colorScheme.onSurfaceVariant
    )
}
