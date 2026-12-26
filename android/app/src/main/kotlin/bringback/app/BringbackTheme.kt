package bringback.app

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Shapes
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp

private val Night = Color(0xFF14213D)
private val Amber = Color(0xFFFFB238)

private val light: ColorScheme = lightColorScheme(
    primary = Night,
    onPrimary = Color.White,
    primaryContainer = Color(0xFFDDE4F5),
    onPrimaryContainer = Night,
    secondary = Color(0xFF8A5A00),
    onSecondary = Color.White,
    secondaryContainer = Color(0xFFFFE2B0),
    onSecondaryContainer = Color(0xFF3B2600),
    tertiary = Color(0xFF1E7A4C),
    onTertiary = Color.White,
    tertiaryContainer = Color(0xFFCDEFDB),
    onTertiaryContainer = Color(0xFF06351D),
    error = Color(0xFFB3261E),
    background = Color(0xFFF4F6FB),
    onBackground = Night,
    surface = Color(0xFFF4F6FB),
    onSurface = Night,
    surfaceVariant = Color(0xFFE4E8F2),
    onSurfaceVariant = Color(0xFF515C75),
    surfaceContainerLowest = Color.White,
    surfaceContainerLow = Color.White,
    surfaceContainer = Color(0xFFEDF0F8),
    surfaceContainerHigh = Color(0xFFE7EBF5),
    surfaceContainerHighest = Color(0xFFE1E6F2),
    outline = Color(0xFF7D879D),
    outlineVariant = Color(0xFFD3D9E6)
)

private val dark: ColorScheme = darkColorScheme(
    primary = Amber,
    onPrimary = Color(0xFF2B1C00),
    primaryContainer = Color(0xFF263555),
    onPrimaryContainer = Color(0xFFDDE4F5),
    secondary = Amber,
    onSecondary = Color(0xFF2B1C00),
    secondaryContainer = Color(0xFF4A3510),
    onSecondaryContainer = Color(0xFFFFE2B0),
    tertiary = Color(0xFF7FD9A6),
    onTertiary = Color(0xFF06351D),
    tertiaryContainer = Color(0xFF16472E),
    onTertiaryContainer = Color(0xFFCDEFDB),
    error = Color(0xFFFFB4AB),
    background = Color(0xFF0C1322),
    onBackground = Color(0xFFE6EAF5),
    surface = Color(0xFF0C1322),
    onSurface = Color(0xFFE6EAF5),
    surfaceVariant = Color(0xFF232E47),
    onSurfaceVariant = Color(0xFFA9B3CA),
    surfaceContainerLowest = Color(0xFF0A101D),
    surfaceContainerLow = Color(0xFF151E33),
    surfaceContainer = Color(0xFF19233A),
    surfaceContainerHigh = Color(0xFF202B45),
    surfaceContainerHighest = Color(0xFF27334F),
    outline = Color(0xFF7D879D),
    outlineVariant = Color(0xFF2E3A56)
)

/** Night blue and amber, the same as the icon, by day and by night. */
@Composable
fun BringbackTheme(content: @Composable () -> Unit) {
    MaterialTheme(
        colorScheme = if (isSystemInDarkTheme()) dark else light,
        shapes = Shapes(
            small = RoundedCornerShape(10.dp),
            medium = RoundedCornerShape(16.dp),
            large = RoundedCornerShape(24.dp),
            extraLarge = RoundedCornerShape(32.dp)
        ),
        content = content
    )
}
