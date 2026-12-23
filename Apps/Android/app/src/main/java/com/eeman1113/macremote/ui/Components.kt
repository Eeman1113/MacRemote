package com.eeman1113.macremote.ui

import android.os.Build
import android.view.HapticFeedbackConstants
import android.view.View
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.LocalIndication
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Devices
import androidx.compose.material.icons.rounded.LaptopMac
import androidx.compose.material.icons.rounded.PanTool
import androidx.compose.material.icons.rounded.Warning
import androidx.compose.material.icons.rounded.WifiTethering
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.eeman1113.macremote.client.ClientUiState
import com.eeman1113.macremote.client.LocalRemoteClient
import com.eeman1113.macremote.client.Phase
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

// region Haptics

/** Haptic feedback that respects the user's Haptics setting at the moment it fires. */
@Stable
class Haptics internal constructor(private val view: View, private val enabled: () -> Boolean) {
    /** Taps, key presses, clicks. */
    fun light() = perform(HapticFeedbackConstants.KEYBOARD_TAP)

    /** Toggles and selection changes. */
    fun selection() = perform(HapticFeedbackConstants.CLOCK_TICK)

    /** Bigger buttons and the start of a drag. */
    fun medium() = perform(HapticFeedbackConstants.CONTEXT_CLICK)

    /** A long-press that "grabs" something. */
    fun heavy() = perform(HapticFeedbackConstants.LONG_PRESS)

    fun confirm() = perform(
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) HapticFeedbackConstants.CONFIRM
        else HapticFeedbackConstants.CONTEXT_CLICK,
    )

    fun reject() = perform(
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) HapticFeedbackConstants.REJECT
        else HapticFeedbackConstants.LONG_PRESS,
    )

    private fun perform(constant: Int) {
        if (enabled()) view.performHapticFeedback(constant)
    }
}

@Composable
fun rememberHaptics(): Haptics {
    val view = LocalView.current
    val settings = LocalRemoteSettings.current
    return remember(view, settings) { Haptics(view) { settings.haptics } }
}

// endregion

// region State helpers

/** Collects the client's UI state. */
@Composable
fun rememberClientState(): ClientUiState {
    val client = LocalRemoteClient.current
    val state by client.state.collectAsState()
    return state
}

/**
 * A value the user is dragging. It wins over the host's value while held, and for a short
 * moment after release so the control doesn't jump back before the Mac reports the new value.
 */
@Stable
class HeldValue internal constructor(private val scope: CoroutineScope) {
    var value by mutableStateOf<Float?>(null)
        private set
    private var job: Job? = null

    fun hold(newValue: Float) {
        job?.cancel()
        value = newValue
    }

    fun release(afterMillis: Long) {
        job?.cancel()
        job = scope.launch {
            delay(afterMillis)
            value = null
        }
    }
}

@Composable
fun rememberHeldValue(): HeldValue {
    val scope = rememberCoroutineScope()
    return remember(scope) { HeldValue(scope) }
}

/** `m:ss`, or `h:mm:ss` for long tracks. */
fun formatTime(seconds: Double): String {
    val total = seconds.coerceAtLeast(0.0).toLong()
    val h = total / 3600
    val m = (total % 3600) / 60
    val s = total % 60
    return if (h > 0) "%d:%02d:%02d".format(h, m, s) else "%d:%02d".format(m, s)
}

// endregion

// region Buttons and tiles

/** A pressable glass surface that shrinks slightly while pressed and fires a haptic. */
@Composable
fun GlassTile(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    shape: Shape = RoundedCornerShape(20.dp),
    tint: Color = Color.Transparent,
    enabled: Boolean = true,
    haptic: (Haptics.() -> Unit)? = { light() },
    contentDescription: String? = null,
    contentAlignment: Alignment = Alignment.Center,
    content: @Composable BoxScope.() -> Unit,
) {
    val haptics = rememberHaptics()
    val interaction = remember { MutableInteractionSource() }
    val pressed by interaction.collectIsPressedAsState()
    val scale by animateFloatAsState(
        targetValue = if (pressed) 0.94f else 1f,
        animationSpec = spring(dampingRatio = 0.55f, stiffness = 700f),
        label = "tileScale",
    )
    Box(
        modifier = modifier
            .graphicsLayer {
                scaleX = scale
                scaleY = scale
                alpha = if (enabled) 1f else 0.45f
            }
            .glass(shape, tint)
            .clickable(
                interactionSource = interaction,
                indication = LocalIndication.current,
                enabled = enabled,
                role = Role.Button,
            ) {
                haptic?.invoke(haptics)
                onClick()
            }
            .then(contentDescription?.let { label -> Modifier.semantics { this.contentDescription = label } } ?: Modifier),
        contentAlignment = contentAlignment,
        content = content,
    )
}

/** A circular glass control, used for transport and system buttons. */
@Composable
fun GlassCircleButton(
    icon: ImageVector,
    contentDescription: String,
    modifier: Modifier = Modifier,
    size: Dp = 64.dp,
    tint: Color = Color.Transparent,
    enabled: Boolean = true,
    onClick: () -> Unit,
) {
    GlassTile(
        onClick = onClick,
        modifier = modifier.size(size),
        shape = CircleShape,
        tint = tint,
        enabled = enabled,
        haptic = { medium() },
        contentDescription = contentDescription,
    ) {
        AnimatedContent(
            targetState = icon,
            transitionSpec = {
                (scaleIn(initialScale = 0.6f) + fadeIn(tween(160))) togetherWith
                    (scaleOut(targetScale = 0.6f) + fadeOut(tween(120)))
            },
            label = "circleIcon",
        ) { target ->
            Icon(
                imageVector = target,
                contentDescription = null,
                modifier = Modifier.size(size * 0.42f),
                tint = MaterialTheme.colorScheme.onSurface,
            )
        }
    }
}

// endregion

// region Status views

/** Shown in place of a control surface when no Mac is connected. */
@Composable
fun NotConnectedView(
    onChooseMac: () -> Unit,
    modifier: Modifier = Modifier,
    contentPadding: PaddingValues = PaddingValues(0.dp),
) {
    val state = rememberClientState()
    val phase = state.phase
    val isWorking = phase is Phase.Connecting || phase is Phase.Pairing
    val title = when {
        phase is Phase.Connecting && phase.isReconnect -> "Reconnecting…"
        phase is Phase.Connecting -> "Connecting…"
        phase is Phase.Pairing -> "Pairing…"
        else -> "Not Connected"
    }
    val message = when {
        phase is Phase.Failed -> phase.message
        isWorking -> "Hang tight."
        else -> "Connect to a Mac running MacRemote Host on the same network."
    }

    val pulse = rememberInfiniteTransition(label = "pulse")
    val pulseAlpha by pulse.animateFloat(
        initialValue = 1f,
        targetValue = 0.35f,
        animationSpec = infiniteRepeatable(tween(900), RepeatMode.Reverse),
        label = "pulseAlpha",
    )

    Box(
        modifier = modifier
            .fillMaxSize()
            .padding(contentPadding)
            .padding(32.dp),
        contentAlignment = Alignment.Center,
    ) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Box(
                modifier = Modifier
                    .size(96.dp)
                    .glass(CircleShape, MaterialTheme.colorScheme.primary.copy(alpha = 0.12f)),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    imageVector = if (isWorking) Icons.Rounded.WifiTethering else Icons.Rounded.Devices,
                    contentDescription = null,
                    modifier = Modifier
                        .size(44.dp)
                        .alpha(if (isWorking) pulseAlpha else 1f),
                    tint = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            Spacer(Modifier.size(20.dp))
            AnimatedContent(targetState = title, label = "notConnectedTitle") {
                Text(it, style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold)
            }
            Spacer(Modifier.size(8.dp))
            Text(
                text = message,
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                textAlign = TextAlign.Center,
                modifier = Modifier.widthIn(max = 320.dp),
            )
            Spacer(Modifier.size(24.dp))
            Button(
                onClick = onChooseMac,
                modifier = Modifier.heightIn(min = 52.dp),
                shape = RoundedCornerShape(26.dp),
                colors = ButtonDefaults.buttonColors(containerColor = RemoteColors.Indigo, contentColor = Color.White),
                contentPadding = PaddingValues(horizontal = 28.dp, vertical = 14.dp),
            ) {
                Text("Choose a Mac", style = MaterialTheme.typography.titleMedium)
            }
        }
    }
}

/** A floating glass banner for command errors. */
@Composable
fun NoticeBanner(text: String, modifier: Modifier = Modifier) {
    Row(
        modifier = modifier
            .padding(horizontal = 16.dp)
            .glass(RoundedCornerShape(percent = 50), MaterialTheme.colorScheme.surface.copy(alpha = 0.55f))
            .padding(horizontal = 16.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Icon(Icons.Rounded.Warning, contentDescription = null, tint = RemoteColors.Orange, modifier = Modifier.size(18.dp))
        Text(text, style = MaterialTheme.typography.bodySmall, fontWeight = FontWeight.Medium)
    }
}

/** An orange-tinted info card (player hints, permission hints). */
@Composable
fun HintCard(icon: ImageVector, text: CharSequence, modifier: Modifier = Modifier, iconTint: Color = RemoteColors.Orange) {
    Row(
        modifier = modifier
            .fillMaxWidth()
            .glass(RoundedCornerShape(20.dp), RemoteColors.Orange.copy(alpha = 0.15f))
            .padding(14.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Icon(icon, contentDescription = null, tint = iconTint, modifier = Modifier.size(22.dp))
        when (text) {
            is androidx.compose.ui.text.AnnotatedString -> Text(text, style = MaterialTheme.typography.bodySmall)
            else -> Text(text.toString(), style = MaterialTheme.typography.bodySmall)
        }
    }
}

/** Explains that the Mac needs Accessibility permission for this feature. */
@Composable
fun PermissionHint(modifier: Modifier = Modifier) {
    val text = remember {
        buildAnnotatedString {
            append("On your Mac, allow ")
            withStyle(SpanStyle(fontWeight = FontWeight.Bold)) { append("MacRemote Host") }
            append(" in System Settings › Privacy & Security › Accessibility.")
        }
    }
    HintCard(icon = Icons.Rounded.PanTool, text = text, modifier = modifier)
}

/** Opens the Mac picker (a sheet over the current tab). Provided by the root screen. */
val LocalOpenMacs = staticCompositionLocalOf<() -> Unit> { {} }

/**
 * Small capsule showing the connected Mac. Tapping it opens the Mac picker. [compact] shows only the
 * status dot and a Mac icon, for crowded toolbars.
 */
@Composable
fun ConnectionPill(modifier: Modifier = Modifier, compact: Boolean = false) {
    val state = rememberClientState()
    val openMacs = LocalOpenMacs.current
    val dotColor = if (state.isConnected) RemoteColors.Green else RemoteColors.Orange
    val name = state.connectedHostName ?: "Not Connected"
    Row(
        modifier = modifier
            .glass(RoundedCornerShape(percent = 50))
            .clickable(role = Role.Button, onClickLabel = "Choose a Mac", onClick = openMacs)
            .semantics(mergeDescendants = true) {
                contentDescription = if (state.isConnected) "Connected to $name" else name
            }
            .padding(horizontal = 12.dp, vertical = 7.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        if (compact) {
            // No room for the name: a laptop with the status dot as a small badge on it.
            Box(Modifier.size(width = 24.dp, height = 20.dp)) {
                Icon(Icons.Rounded.LaptopMac, contentDescription = null, modifier = Modifier.size(20.dp).align(Alignment.BottomStart))
                Box(
                    Modifier
                        .align(Alignment.TopEnd)
                        .size(9.dp)
                        .background(MaterialTheme.colorScheme.surface, CircleShape)
                        .padding(1.5.dp)
                        .background(dotColor, CircleShape),
                )
            }
        } else {
            Box(
                Modifier
                    .size(7.dp)
                    .background(dotColor, CircleShape),
            )
            Text(
                text = name,
                style = MaterialTheme.typography.labelLarge,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

/** A titled glass card section. */
@Composable
fun GlassCard(
    title: String,
    icon: ImageVector,
    modifier: Modifier = Modifier,
    content: @Composable ColumnScope.() -> Unit,
) {
    Column(
        modifier = modifier
            .fillMaxWidth()
            .glass(RoundedCornerShape(28.dp))
            .padding(18.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Icon(icon, contentDescription = null, modifier = Modifier.size(20.dp), tint = MaterialTheme.colorScheme.primary)
            Text(title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
        }
        content()
    }
}

/** A non-lazy grid for use inside scrolling columns. */
@Composable
fun <T> SimpleGrid(
    items: List<T>,
    columns: Int,
    modifier: Modifier = Modifier,
    horizontalSpacing: Dp = 10.dp,
    verticalSpacing: Dp = 10.dp,
    key: ((T) -> Any)? = null,
    itemContent: @Composable (T) -> Unit,
) {
    Column(modifier = modifier, verticalArrangement = Arrangement.spacedBy(verticalSpacing)) {
        for (row in items.chunked(columns)) {
            Row(horizontalArrangement = Arrangement.spacedBy(horizontalSpacing)) {
                for (item in row) {
                    Box(Modifier.weight(1f)) {
                        if (key != null) {
                            androidx.compose.runtime.key(key(item)) { itemContent(item) }
                        } else {
                            itemContent(item)
                        }
                    }
                }
                repeat(columns - row.size) { Spacer(Modifier.weight(1f)) }
            }
        }
    }
}

// endregion
