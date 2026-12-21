package com.eeman1113.macremote.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.unit.dp

/** System-style colors matching the iOS app's palette. */
object RemoteColors {
    val Indigo = Color(0xFF5E5CE6)
    val IndigoLight = Color(0xFF8E8CFF)
    val Blue = Color(0xFF0A84FF)
    val Purple = Color(0xFFBF5AF2)
    val Cyan = Color(0xFF64D2FF)
    val Orange = Color(0xFFFF9F0A)
    val Green = Color(0xFF30D158)
    val Red = Color(0xFFFF453A)

    val DarkBase = Color(0xFF07070E)
    val LightBase = Color(0xFFF3F3F9)
}

private val DarkColors = darkColorScheme(
    primary = RemoteColors.IndigoLight,
    onPrimary = Color.White,
    primaryContainer = RemoteColors.Indigo,
    onPrimaryContainer = Color.White,
    secondary = RemoteColors.Cyan,
    onSecondary = Color.Black,
    tertiary = RemoteColors.Purple,
    background = RemoteColors.DarkBase,
    onBackground = Color.White,
    surface = Color(0xFF12121C),
    onSurface = Color.White,
    surfaceVariant = Color(0xFF1E1E2C),
    onSurfaceVariant = Color(0xFFB4B4C6),
    surfaceContainer = Color(0xFF161622),
    surfaceContainerHigh = Color(0xFF1C1C2A),
    surfaceContainerHighest = Color(0xFF242434),
    outline = Color(0x33FFFFFF),
    outlineVariant = Color(0x1FFFFFFF),
    error = RemoteColors.Red,
)

private val LightColors = lightColorScheme(
    primary = RemoteColors.Indigo,
    onPrimary = Color.White,
    primaryContainer = Color(0xFFDCDBFF),
    onPrimaryContainer = Color(0xFF16145C),
    secondary = RemoteColors.Blue,
    tertiary = RemoteColors.Purple,
    background = RemoteColors.LightBase,
    onBackground = Color(0xFF101018),
    surface = Color(0xFFFAFAFF),
    onSurface = Color(0xFF101018),
    surfaceVariant = Color(0xFFE8E8F2),
    onSurfaceVariant = Color(0xFF5A5A6E),
    surfaceContainer = Color(0xFFF0F0F8),
    surfaceContainerHigh = Color(0xFFEAEAF4),
    surfaceContainerHighest = Color(0xFFE2E2EE),
    outline = Color(0x33000000),
    outlineVariant = Color(0x1A000000),
    error = Color(0xFFD70015),
)

/** How translucent "glass" surfaces are drawn in the current theme. */
@Immutable
data class GlassStyle(
    val fill: Color,
    val borderTop: Color,
    val borderBottom: Color,
    val isDark: Boolean,
)

private val DarkGlass = GlassStyle(
    fill = Color.White.copy(alpha = 0.09f),
    borderTop = Color.White.copy(alpha = 0.22f),
    borderBottom = Color.White.copy(alpha = 0.05f),
    isDark = true,
)

private val LightGlass = GlassStyle(
    fill = Color.White.copy(alpha = 0.55f),
    borderTop = Color.White.copy(alpha = 0.9f),
    borderBottom = Color.Black.copy(alpha = 0.06f),
    isDark = false,
)

val LocalGlassStyle = staticCompositionLocalOf { DarkGlass }

@Composable
fun MacRemoteTheme(
    darkTheme: Boolean = isSystemInDarkTheme(),
    content: @Composable () -> Unit,
) {
    // Dynamic color is intentionally off: the indigo accent is part of the app's identity.
    MaterialTheme(
        colorScheme = if (darkTheme) DarkColors else LightColors,
        typography = Typography(),
    ) {
        CompositionLocalProvider(
            LocalGlassStyle provides if (darkTheme) DarkGlass else LightGlass,
            content = content,
        )
    }
}

/**
 * A translucent, rounded "glass" surface: a light fill, an optional color tint and a hairline
 * border that's brighter at the top, like light catching the edge of a pane.
 */
@Composable
fun Modifier.glass(
    shape: Shape = RoundedCornerShape(28.dp),
    tint: Color = Color.Transparent,
): Modifier {
    val style = LocalGlassStyle.current
    return this
        .clip(shape)
        .background(style.fill, shape)
        .then(if (tint.alpha > 0f) Modifier.background(tint, shape) else Modifier)
        .border(
            width = 1.dp,
            brush = Brush.verticalGradient(listOf(style.borderTop, style.borderBottom)),
            shape = shape,
        )
}

/** The shared app background: soft color blobs over a dark base, like the iOS mesh gradient. */
@Composable
fun RemoteBackground(
    modifier: Modifier = Modifier,
    content: @Composable BoxScope.() -> Unit = {},
) {
    val dark = LocalGlassStyle.current.isDark
    val base = if (dark) RemoteColors.DarkBase else RemoteColors.LightBase
    val strength = if (dark) 1f else 0.55f
    Box(
        modifier = modifier
            .fillMaxSize()
            .background(base)
            .drawBehind {
                val w = size.width
                val h = size.height
                val radius = maxOf(w, h) * 0.62f
                // (x, y, color, alpha) laid out like the 3×3 mesh used on iOS.
                val blobs = listOf(
                    Blob(0f, 0f, Color(0xFF5856D6), 0.55f),
                    Blob(0.5f, 0f, RemoteColors.Blue, 0.35f),
                    Blob(1f, 0f, RemoteColors.Purple, 0.45f),
                    Blob(0f, 0.5f, RemoteColors.Blue, 0.25f),
                    Blob(1f, 0.5f, RemoteColors.Cyan, 0.2f),
                    Blob(0f, 1f, RemoteColors.Purple, 0.3f),
                    Blob(0.5f, 1f, Color(0xFF5856D6), 0.25f),
                    Blob(1f, 1f, RemoteColors.Blue, 0.4f),
                )
                for (blob in blobs) {
                    val center = Offset(blob.x * w, blob.y * h)
                    drawRect(
                        brush = Brush.radialGradient(
                            colors = listOf(
                                blob.color.copy(alpha = blob.alpha * strength),
                                blob.color.copy(alpha = blob.alpha * strength * 0.35f),
                                Color.Transparent,
                            ),
                            center = center,
                            radius = radius,
                        ),
                    )
                }
            },
        content = content,
    )
}

private class Blob(val x: Float, val y: Float, val color: Color, val alpha: Float)
