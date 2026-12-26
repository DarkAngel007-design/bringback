package bringback.app

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp

/** The one thing to do on a screen. */
@Composable
fun BigButton(text: String, onClick: () -> Unit) =
    Pill(text, MaterialTheme.colorScheme.primary, MaterialTheme.colorScheme.onPrimary, null, onClick)

/** Anything else that can be done there. */
@Composable
fun QuietButton(text: String, onClick: () -> Unit) {
    val berry = MaterialTheme.berry
    Pill(text, berry.panel, MaterialTheme.colorScheme.onSurface, BorderStroke(1.dp, berry.edge), onClick)
}

@Composable
private fun Pill(text: String, fill: Color, ink: Color, edge: BorderStroke?, onClick: () -> Unit) {
    val touches = remember { MutableInteractionSource() }
    Surface(
        onClick,
        Modifier.givesWay(touches).fillMaxWidth().heightIn(min = 58.dp).semantics { role = Role.Button },
        shape = CircleShape,
        color = fill,
        contentColor = ink,
        border = edge,
        interactionSource = touches
    ) {
        Box(Modifier.padding(horizontal = 20.dp, vertical = 12.dp), contentAlignment = Alignment.Center) {
            Text(text, style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center)
        }
    }
}

/** One of the three ways to pick something. */
@Composable
fun Tile(text: String, icon: Int, color: Color, modifier: Modifier = Modifier, onClick: () -> Unit) {
    val touches = remember { MutableInteractionSource() }
    Surface(
        onClick,
        modifier.givesWay(touches).heightIn(min = 92.dp).semantics { role = Role.Button },
        shape = MaterialTheme.shapes.large,
        color = color,
        contentColor = MaterialTheme.berry.onColor,
        interactionSource = touches
    ) {
        Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.SpaceBetween) {
            Icon(painterResource(icon), null, Modifier.size(28.dp))
            Text(text, Modifier.padding(top = 12.dp), style = MaterialTheme.typography.titleMedium, maxLines = 1)
        }
    }
}

/** Dark or white glass, with the light behind it still there. With [onClick], it can be tapped. */
@Composable
fun Panel(
    modifier: Modifier = Modifier,
    shape: Shape = MaterialTheme.shapes.large,
    onClick: (() -> Unit)? = null,
    content: @Composable () -> Unit
) {
    val berry = MaterialTheme.berry
    val ink = MaterialTheme.colorScheme.onSurface
    val edge = BorderStroke(1.dp, berry.edge)
    if (onClick == null) {
        Surface(modifier, shape, berry.panel, ink, border = edge, content = content)
    } else {
        Surface(
            onClick,
            modifier,
            shape = shape,
            color = berry.panel,
            contentColor = ink,
            border = edge,
            content = content
        )
    }
}
