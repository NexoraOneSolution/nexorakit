package com.nexoraonesolution.nexorakit.ui.theme

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import com.nexoraonesolution.nexorakit.checkup.Status

/** NexoraOne brand: black tile, white N, orange one. */
val BrandOrange = Color(0xFFFF3400)
val BrandBlack = Color(0xFF0B0B0C)

val StatusPass = Color(0xFF22A06B)
val StatusWarn = Color(0xFFE2A400)
val StatusFail = Color(0xFFE5484D)
val StatusUnknown = Color(0xFF8B8D98)

fun Status.color(): Color = when (this) {
    Status.PASS -> StatusPass
    Status.WARN -> StatusWarn
    Status.FAIL -> StatusFail
    Status.UNKNOWN -> StatusUnknown
}

private val Dark = darkColorScheme(
    primary = BrandOrange,
    onPrimary = Color.White,
    secondary = Color(0xFFFF6A3D),
    background = BrandBlack,
    onBackground = Color(0xFFEDEDEF),
    surface = Color(0xFF141416),
    onSurface = Color(0xFFEDEDEF),
    surfaceVariant = Color(0xFF1E1E21),
    onSurfaceVariant = Color(0xFFA9A9B2),
    surfaceContainer = Color(0xFF141416),
)

private val Light = lightColorScheme(
    primary = BrandOrange,
    onPrimary = Color.White,
    secondary = Color(0xFFC72800),
    background = Color(0xFFF7F7F8),
    onBackground = BrandBlack,
    surface = Color.White,
    onSurface = BrandBlack,
    surfaceVariant = Color(0xFFEFEFF1),
    onSurfaceVariant = Color(0xFF5B5B66),
    surfaceContainer = Color.White,
)

@Composable
fun NexoraTheme(dark: Boolean = isSystemInDarkTheme(), content: @Composable () -> Unit) {
    MaterialTheme(colorScheme = if (dark) Dark else Light, content = content)
}
