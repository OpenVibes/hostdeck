package com.openvibes.hostdeck.ui

import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp

object HdColors {
    val Bg = Color(0xFF0A0B0F)
    val InputBg = Color(0xFF0B0D12)
    val NavBg = Color(0xFF0E1016)
    val Panel = Color(0xFF12141B)
    val Panel2 = Color(0xFF181B24)
    val ItemBg = Color(0x0FFFFFFF)
    val Line = Color(0x18FFFFFF)
    val Line2 = Color(0x28FFFFFF)
    val Text = Color(0xFFEEF1F6)
    val Muted = Color(0xFF8B93A7)
    val Lime = Color(0xFFB8FF5C)
    val LimeSoft = Color(0x22B8FF5C)
    val OnLime = Color(0xFF10140A)
    val Cyan = Color(0xFF5CE1FF)
    val CyanSoft = Color(0x225CE1FF)
    val Red = Color(0xFFFF6B6B)
    val RedSoft = Color(0x24FF6B6B)
    val Amber = Color(0xFFFFBE5C)
    val AmberSoft = Color(0x22FFBE5C)
    val DotIdle = Color(0xFF555B6A)
}

private val HostdeckColorScheme = darkColorScheme(
    primary = HdColors.Lime,
    onPrimary = HdColors.OnLime,
    primaryContainer = HdColors.LimeSoft,
    onPrimaryContainer = HdColors.Lime,
    secondary = HdColors.Cyan,
    onSecondary = HdColors.OnLime,
    secondaryContainer = HdColors.CyanSoft,
    onSecondaryContainer = HdColors.Cyan,
    tertiary = HdColors.Amber,
    background = HdColors.Bg,
    onBackground = HdColors.Text,
    surface = HdColors.Panel,
    onSurface = HdColors.Text,
    surfaceVariant = HdColors.Panel2,
    onSurfaceVariant = HdColors.Muted,
    outline = HdColors.Line2,
    outlineVariant = HdColors.Line,
    error = HdColors.Red,
    onError = HdColors.OnLime,
    errorContainer = HdColors.RedSoft,
    onErrorContainer = HdColors.Red,
)

private val HostdeckTypography = Typography(
    headlineMedium = TextStyle(
        fontWeight = FontWeight.Bold,
        fontSize = 26.sp,
        lineHeight = 32.sp,
        letterSpacing = (-0.5).sp,
        color = HdColors.Text,
    ),
    titleMedium = TextStyle(
        fontWeight = FontWeight.SemiBold,
        fontSize = 16.sp,
        lineHeight = 22.sp,
        color = HdColors.Text,
    ),
    labelMedium = TextStyle(
        fontWeight = FontWeight.SemiBold,
        fontSize = 12.sp,
        letterSpacing = 0.9.sp,
        color = HdColors.Muted,
    ),
    bodyMedium = TextStyle(
        fontWeight = FontWeight.Normal,
        fontSize = 14.sp,
        lineHeight = 20.sp,
        color = HdColors.Text,
    ),
    bodySmall = TextStyle(
        fontWeight = FontWeight.Normal,
        fontSize = 12.5.sp,
        lineHeight = 17.sp,
        color = HdColors.Muted,
    ),
)

val MonoFont: FontFamily = FontFamily.Monospace

@Composable
fun HostdeckTheme(content: @Composable () -> Unit) {
    MaterialTheme(
        colorScheme = HostdeckColorScheme,
        typography = HostdeckTypography,
        content = content,
    )
}
