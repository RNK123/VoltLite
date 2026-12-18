package com.voltlite.app.ui.theme

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

object VoltColors {
    val Background = Color(0xFF080B10)
    val Surface = Color(0xFF111622)
    val SurfaceElevated = Color(0xFF192233)
    val SurfaceCardHover = Color(0xFF1F2A3E)
    val Border = Color(0xFF243045)
    val BorderSubtle = Color(0xFF1B2436)
    val BorderActive = Color(0x66FFB020)
    val BorderEmeraldActive = Color(0x6622C55E)
    val AccentAmber = Color(0xFFFFB020)
    val AccentEmerald = Color(0xFF22C55E)
    val AccentCyan = Color(0xFF38BDF8)
    val AccentCoral = Color(0xFFF43F5E)
    val TextPrimary = Color(0xFFF8FAFC)
    val TextSecondary = Color(0xFF94A3B8)

    // Pre-computed alpha variants to avoid repeated Color.copy() allocations during recomposition
    val Bg70 = Background.copy(alpha = 0.70f)
    val Bg85 = Background.copy(alpha = 0.85f)
    val Amber10 = AccentAmber.copy(alpha = 0.10f)
    val Amber14 = AccentAmber.copy(alpha = 0.14f)
    val Amber16 = AccentAmber.copy(alpha = 0.16f)
    val Amber18 = AccentAmber.copy(alpha = 0.18f)
    val Amber20 = AccentAmber.copy(alpha = 0.20f)
    val Amber28 = AccentAmber.copy(alpha = 0.28f)
    val Amber35 = AccentAmber.copy(alpha = 0.35f)
    val Amber50 = AccentAmber.copy(alpha = 0.50f)
    val Amber65 = AccentAmber.copy(alpha = 0.65f)
    val Cyan12 = AccentCyan.copy(alpha = 0.12f)
    val Cyan14 = AccentCyan.copy(alpha = 0.14f)
    val Cyan16 = AccentCyan.copy(alpha = 0.16f)
    val Cyan18 = AccentCyan.copy(alpha = 0.18f)
    val Cyan22 = AccentCyan.copy(alpha = 0.22f)
    val Cyan26 = AccentCyan.copy(alpha = 0.26f)
    val Cyan28 = AccentCyan.copy(alpha = 0.28f)
    val Cyan40 = AccentCyan.copy(alpha = 0.40f)
    val Cyan45 = AccentCyan.copy(alpha = 0.45f)
    val Cyan70 = AccentCyan.copy(alpha = 0.70f)
    val Cyan90 = AccentCyan.copy(alpha = 0.90f)
    val Emerald12 = AccentEmerald.copy(alpha = 0.12f)
    val Emerald14 = AccentEmerald.copy(alpha = 0.14f)
    val Emerald18 = AccentEmerald.copy(alpha = 0.18f)
    val Emerald22 = AccentEmerald.copy(alpha = 0.22f)
    val Emerald28 = AccentEmerald.copy(alpha = 0.28f)
    val Emerald40 = AccentEmerald.copy(alpha = 0.40f)
    val Emerald50 = AccentEmerald.copy(alpha = 0.50f)
    val Emerald65 = AccentEmerald.copy(alpha = 0.65f)
    val Coral12 = AccentCoral.copy(alpha = 0.12f)
    val Coral14 = AccentCoral.copy(alpha = 0.14f)
    val Coral28 = AccentCoral.copy(alpha = 0.28f)
    val Coral60 = AccentCoral.copy(alpha = 0.60f)
    val TextPrimary92 = TextPrimary.copy(alpha = 0.92f)
    val TextSecondary40 = TextSecondary.copy(alpha = 0.40f)
    val TextSecondary70 = TextSecondary.copy(alpha = 0.70f)
    val TextSecondary75 = TextSecondary.copy(alpha = 0.75f)
    val WindowFrame = Color(0xFF1E293B)
    val WindowSkyTop = Color(0x590EA5E9) // 0xFF0EA5E9 @ 35% alpha
    val ShutterSlat = Color(0xFF475569)
}

internal object VoltShapes {
    val Pill = RoundedCornerShape(50)
    val Card24 = RoundedCornerShape(24.dp)
    val Card22 = RoundedCornerShape(22.dp)
    val Card20 = RoundedCornerShape(20.dp)
    val Card18 = RoundedCornerShape(18.dp)
    val Card16 = RoundedCornerShape(16.dp)
    val Card14 = RoundedCornerShape(14.dp)
    val Card12 = RoundedCornerShape(12.dp)
    val Card10 = RoundedCornerShape(10.dp)
}

internal object VoltBorders {
    val Default = BorderStroke(1.dp, VoltColors.Border)
    val Subtle = BorderStroke(1.dp, VoltColors.BorderSubtle)
    val Active = BorderStroke(1.dp, VoltColors.BorderActive)
    val EmeraldActive = BorderStroke(1.dp, VoltColors.BorderEmeraldActive)
    val Amber = BorderStroke(1.dp, VoltColors.AccentAmber)
    val Amber35 = BorderStroke(1.dp, VoltColors.Amber35)
    val Amber50 = BorderStroke(1.dp, VoltColors.Amber50)
    val Amber65 = BorderStroke(1.dp, VoltColors.Amber65)
    val Cyan = BorderStroke(1.dp, VoltColors.AccentCyan)
    val Cyan40 = BorderStroke(1.dp, VoltColors.Cyan40)
    val Cyan28 = BorderStroke(1.dp, VoltColors.Cyan28)
    val Emerald = BorderStroke(1.dp, VoltColors.AccentEmerald)
    val Emerald65 = BorderStroke(1.dp, VoltColors.Emerald65)
    val Emerald50 = BorderStroke(1.dp, VoltColors.Emerald50)
    val Emerald40 = BorderStroke(1.dp, VoltColors.Emerald40)
    val Emerald28 = BorderStroke(1.dp, VoltColors.Emerald28)
    val Coral60 = BorderStroke(1.dp, VoltColors.Coral60)
    val Coral28 = BorderStroke(1.dp, VoltColors.Coral28)
    val Amber28 = BorderStroke(1.dp, VoltColors.Amber28)
}

internal object VoltBrushes {
    val LogoGradient = Brush.linearGradient(
        listOf(VoltColors.Amber28, VoltColors.SurfaceElevated)
    )
    val ShutterProgress = Brush.horizontalGradient(
        listOf(VoltColors.Cyan70, VoltColors.AccentCyan)
    )
    val SparklineFill = Brush.verticalGradient(
        listOf(VoltColors.Amber28, Color.Transparent)
    )
    val WindowSky = Brush.verticalGradient(
        listOf(VoltColors.WindowSkyTop, VoltColors.WindowFrame)
    )
}

private val DarkColors = darkColorScheme(
    primary = VoltColors.AccentAmber,
    onPrimary = Color(0xFF090C12),
    secondary = VoltColors.AccentCyan,
    onSecondary = Color(0xFF090C12),
    tertiary = VoltColors.AccentEmerald,
    background = VoltColors.Background,
    onBackground = VoltColors.TextPrimary,
    surface = VoltColors.Surface,
    onSurface = VoltColors.TextPrimary,
    surfaceVariant = VoltColors.SurfaceElevated,
    onSurfaceVariant = VoltColors.TextSecondary,
    outline = VoltColors.Border,
    error = VoltColors.AccentCoral
)

private val VoltTypography = Typography(
    headlineMedium = TextStyle(
        fontSize = 26.sp,
        fontWeight = FontWeight.Bold,
        letterSpacing = (-0.5).sp,
        color = VoltColors.TextPrimary
    ),
    titleLarge = TextStyle(
        fontSize = 20.sp,
        fontWeight = FontWeight.SemiBold,
        letterSpacing = (-0.2).sp,
        fontFeatureSettings = "tnum",
        color = VoltColors.TextPrimary
    ),
    titleMedium = TextStyle(
        fontSize = 15.5.sp,
        fontWeight = FontWeight.SemiBold,
        fontFeatureSettings = "tnum",
        color = VoltColors.TextPrimary
    ),
    bodyMedium = TextStyle(
        fontSize = 14.sp,
        color = VoltColors.TextSecondary
    ),
    labelLarge = TextStyle(
        fontSize = 13.sp,
        fontWeight = FontWeight.SemiBold,
        fontFeatureSettings = "tnum"
    ),
    labelMedium = TextStyle(
        fontSize = 12.sp,
        fontWeight = FontWeight.Medium,
        fontFeatureSettings = "tnum"
    )
)

@Composable
fun VoltLiteTheme(content: @Composable () -> Unit) {
    MaterialTheme(
        colorScheme = DarkColors,
        typography = VoltTypography,
        content = content
    )
}
