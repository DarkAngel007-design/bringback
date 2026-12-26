package bringback.app

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Shapes
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.ExperimentalTextApi
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontVariation
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

private val Pink = Color(0xFFFF7AB8)
private val Night = Color(0xFF07070D)
private val Ink = Color(0xFF12121C)

/** What Material has no name for: the light behind everything, and the panels that let it through. */
data class Berry(
    val leftLight: Color,
    val rightLight: Color,
    val lightStrength: Float,
    val wave: Color,
    /** Around the big shape: light in the dark, and a shadow by day. */
    val halo: Color,
    val photos: Color,
    val files: Color,
    val copied: Color,
    val onColor: Color,
    val panel: Color,
    val edge: Color,
    val ring: Color,
    val track: Color
)

private val darkBerry = Berry(
    leftLight = Color(0xFF7A2BFF),
    rightLight = Color(0xFFFF2E88),
    lightStrength = 0.95f,
    wave = Pink,
    halo = Pink.copy(alpha = 0.5f),
    photos = Color(0xFFFFB3D9),
    files = Color(0xFFCF9BFF),
    copied = Color(0xFF9D93FF),
    onColor = Color(0xFF111111),
    panel = Color(0xC40E0E19),
    edge = Color(0x26FFFFFF),
    ring = Pink,
    track = Color(0x30FFFFFF)
)

private val lightBerry = darkBerry.copy(
    // Paler than the pink shape, or the shape would melt into it.
    lightStrength = 0.4f,
    halo = Color(0x3D4A1060),
    panel = Color(0xD9FFFFFF),
    edge = Color.White,
    // Pink on white is too faint for a thin line.
    ring = Ink,
    track = Color(0x2412121C)
)

private val LocalBerry = staticCompositionLocalOf { darkBerry }

val MaterialTheme.berry: Berry
    @Composable get() = LocalBerry.current

private val dark: ColorScheme = darkColorScheme(
    primary = Pink,
    onPrimary = Color(0xFF111111),
    primaryContainer = Color(0xFF2C2145),
    onPrimaryContainer = Color(0xFFE9DDFF),
    secondary = Color(0xFFCF9BFF),
    onSecondary = Color(0xFF111111),
    secondaryContainer = Color(0xFF2C2145),
    onSecondaryContainer = Color(0xFFE9DDFF),
    tertiary = Pink,
    onTertiary = Color(0xFF111111),
    error = Color(0xFFFFB4AB),
    background = Night,
    onBackground = Color.White,
    surface = Night,
    onSurface = Color.White,
    surfaceVariant = Color(0xFF242234),
    onSurfaceVariant = Color(0xFFD0D1E2),
    surfaceContainerLowest = Night,
    surfaceContainerLow = Color(0xFF12111E),
    surfaceContainer = Color(0xFF1A1829),
    surfaceContainerHigh = Color(0xFF211F33),
    surfaceContainerHighest = Color(0xFF29263E),
    outline = Color(0xFF8E8CA6),
    outlineVariant = Color(0xFF34314A)
)

private val light: ColorScheme = lightColorScheme(
    primary = Ink,
    onPrimary = Color.White,
    primaryContainer = Color(0xFFE9DDFF),
    onPrimaryContainer = Color(0xFF2C1A55),
    secondary = Color(0xFF6A2FC9),
    onSecondary = Color.White,
    secondaryContainer = Color(0xFFE9DDFF),
    onSecondaryContainer = Color(0xFF2C1A55),
    tertiary = Pink,
    onTertiary = Color(0xFF111111),
    error = Color(0xFFB3261E),
    background = Color(0xFFFBFAFF),
    onBackground = Ink,
    surface = Color(0xFFFBFAFF),
    onSurface = Ink,
    surfaceVariant = Color(0xFFEAE7F4),
    onSurfaceVariant = Color(0xFF4B4B5C),
    surfaceContainerLowest = Color.White,
    surfaceContainerLow = Color.White,
    surfaceContainer = Color(0xFFF4F1FB),
    surfaceContainerHigh = Color(0xFFEEEAF8),
    surfaceContainerHighest = Color(0xFFE8E3F4),
    outline = Color(0xFF7B788E),
    outlineVariant = Color(0xFFDCD7EA)
)

@OptIn(ExperimentalTextApi::class)
private fun family(font: Int, vararg weights: FontWeight) = FontFamily(
    weights.map { Font(font, it, variationSettings = FontVariation.Settings(FontVariation.weight(it.weight))) }
)

private val Outfit =
    family(R.font.outfit, FontWeight.Normal, FontWeight.Medium, FontWeight.SemiBold, FontWeight.Bold)

/** The wide letters of titles and of the six digits. */
private val Unbounded = family(R.font.unbounded, FontWeight.ExtraBold)

private val letters = Typography().run {
    fun title(size: Int) = TextStyle(
        fontFamily = Unbounded,
        fontWeight = FontWeight.ExtraBold,
        fontSize = size.sp,
        lineHeight = (size * 1.1f).sp,
        letterSpacing = (-size * 0.035f).sp
    )
    copy(
        displayLarge = title(84).copy(lineHeight = 86.sp),
        displayMedium = title(44),
        displaySmall = title(36),
        headlineLarge = title(34),
        headlineMedium = title(28),
        headlineSmall = title(24),
        titleLarge = titleLarge.copy(fontFamily = Outfit, fontWeight = FontWeight.Bold),
        titleMedium = titleMedium.copy(fontFamily = Outfit, fontWeight = FontWeight.Bold, fontSize = 17.sp),
        titleSmall = titleSmall.copy(fontFamily = Outfit, fontWeight = FontWeight.SemiBold),
        bodyLarge = bodyLarge.copy(fontFamily = Outfit, fontSize = 17.sp, letterSpacing = 0.sp),
        bodyMedium = bodyMedium.copy(fontFamily = Outfit, fontSize = 15.sp, letterSpacing = 0.sp),
        bodySmall = bodySmall.copy(fontFamily = Outfit, letterSpacing = 0.sp),
        labelLarge = labelLarge.copy(fontFamily = Outfit, fontWeight = FontWeight.SemiBold, fontSize = 15.sp),
        labelMedium = labelMedium.copy(fontFamily = Outfit),
        labelSmall = labelSmall.copy(fontFamily = Outfit)
    )
}

/** Pink, lilac and violet. Made for the dark first, and for the day too. */
@Composable
fun BringbackTheme(content: @Composable () -> Unit) {
    val isDark = isSystemInDarkTheme()
    CompositionLocalProvider(LocalBerry provides if (isDark) darkBerry else lightBerry) {
        MaterialTheme(
            colorScheme = if (isDark) dark else light,
            typography = letters,
            shapes = Shapes(
                small = RoundedCornerShape(12.dp),
                medium = RoundedCornerShape(18.dp),
                large = RoundedCornerShape(26.dp),
                extraLarge = RoundedCornerShape(40.dp)
            ),
            content = content
        )
    }
}
