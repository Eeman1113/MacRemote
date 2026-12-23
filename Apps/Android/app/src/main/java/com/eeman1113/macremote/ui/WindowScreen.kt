package com.eeman1113.macremote.ui

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.content.pm.ActivityInfo
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.calculateEndPadding
import androidx.compose.foundation.layout.calculateStartPadding
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.Help
import androidx.compose.material.icons.rounded.AdsClick
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.CheckBox
import androidx.compose.material.icons.rounded.CheckBoxOutlineBlank
import androidx.compose.material.icons.rounded.Cancel
import androidx.compose.material.icons.rounded.DesktopMac
import androidx.compose.material.icons.rounded.Fullscreen
import androidx.compose.material.icons.rounded.FullscreenExit
import androidx.compose.material.icons.rounded.Keyboard
import androidx.compose.material.icons.rounded.LaptopMac
import androidx.compose.material.icons.rounded.MoreHoriz
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.PauseCircle
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.automirrored.rounded.ScreenShare
import androidx.compose.material.icons.rounded.SystemUpdate
import androidx.compose.material.icons.rounded.TouchApp
import androidx.compose.material.icons.rounded.UnfoldMore
import androidx.compose.material.icons.rounded.Visibility
import androidx.compose.material.icons.rounded.VisibilityOff
import androidx.compose.material.icons.rounded.Warning
import androidx.compose.material.icons.rounded.ZoomIn
import androidx.compose.material.icons.rounded.ZoomOut
import androidx.compose.material.icons.rounded.ZoomOutMap
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.currentStateAsState
import com.eeman1113.macremote.MainActivity
import com.eeman1113.macremote.client.LocalRemoteClient
import com.eeman1113.macremote.protocol.KeyModifier
import com.eeman1113.macremote.protocol.MacKeyCode
import com.eeman1113.macremote.protocol.RemoteCommand
import com.eeman1113.macremote.protocol.WindowErrorCode
import com.eeman1113.macremote.window.WindowPhase
import com.eeman1113.macremote.window.WindowQuality
import com.eeman1113.macremote.window.WindowStream
import com.eeman1113.macremote.window.WindowUiState
import java.util.Locale

/** Height shared by every chip and round button in Window's bars. */
private val ChipHeight = 40.dp
private val BarButtonSize = 44.dp

// region Shared plumbing

/**
 * Registers a screen showing the stream with the shared [WindowStream] while it's composed, [visible]
 * and the app is in the foreground. The stream keeps running while any viewer is visible.
 */
@Composable
fun WindowViewerVisibility(stream: WindowStream, viewer: String, visible: Boolean) {
    val lifecycle by LocalLifecycleOwner.current.lifecycle.currentStateAsState()
    val effective = visible && lifecycle.isAtLeast(Lifecycle.State.STARTED)
    DisposableEffect(stream, viewer, effective) {
        stream.setViewerVisible(effective, viewer)
        onDispose { if (effective) stream.setViewerVisible(false, viewer) }
    }
}

private tailrec fun Context.findActivity(): Activity? = when (this) {
    is Activity -> this
    is ContextWrapper -> baseContext.findActivity()
    else -> null
}

/** The app is portrait-only on phones, except while Window is on screen, where landscape shows a wide Mac display better. */
@Composable
private fun AllowLandscape() {
    val activity = LocalContext.current.findActivity() ?: return
    DisposableEffect(activity) {
        activity.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_FULL_USER
        onDispose { activity.requestedOrientation = MainActivity.defaultOrientation(activity) }
    }
}

/** Hides the status and navigation bars while [enabled] (swipe from an edge shows them briefly). */
@Composable
private fun ImmersiveMode(enabled: Boolean) {
    val view = LocalView.current
    val window = LocalContext.current.findActivity()?.window ?: return
    DisposableEffect(enabled, window) {
        val controller = WindowCompat.getInsetsController(window, view)
        if (enabled) {
            controller.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            controller.hide(WindowInsetsCompat.Type.systemBars())
        } else {
            controller.show(WindowInsetsCompat.Type.systemBars())
        }
        onDispose { controller.show(WindowInsetsCompat.Type.systemBars()) }
    }
}

/** Keeps the screen awake while the Mac's screen is being watched. */
@Composable
private fun KeepScreenOn(enabled: Boolean) {
    val view = LocalView.current
    DisposableEffect(enabled, view) {
        view.keepScreenOn = enabled
        onDispose { view.keepScreenOn = false }
    }
}

// endregion

// region Window tab

/** Window: a live view of the Mac's screen with zoom, pan, display switching and built-in remote control. */
@Composable
fun WindowScreen(
    contentPadding: PaddingValues,
    onChooseMac: () -> Unit,
    isFullScreen: Boolean,
    onFullScreenChange: (Boolean) -> Unit,
) {
    val client = LocalRemoteClient.current
    val state = rememberClientState()
    val stream = client.window
    val currentOnFullScreenChange by rememberUpdatedState(onFullScreenChange)

    WindowViewerVisibility(stream, "window", visible = true)
    AllowLandscape()
    DisposableEffect(Unit) { onDispose { currentOnFullScreenChange(false) } }
    LaunchedEffect(state.supportsWindow) { if (!state.supportsWindow) currentOnFullScreenChange(false) }

    when {
        !state.isConnected -> NotConnectedView(onChooseMac = onChooseMac, contentPadding = contentPadding)
        state.hostState == null -> Box(Modifier.fillMaxSize().padding(contentPadding), contentAlignment = Alignment.Center) {
            CircularProgressIndicator(color = MaterialTheme.colorScheme.primary)
        }
        !state.supportsWindow -> UpdateHostView(contentPadding)
        else -> WindowContent(stream, contentPadding, isFullScreen, onFullScreenChange)
    }
}

@Composable
private fun UpdateHostView(contentPadding: PaddingValues) {
    Box(Modifier.fillMaxSize().padding(contentPadding).padding(24.dp), contentAlignment = Alignment.Center) {
        StatusCard(
            icon = Icons.Rounded.SystemUpdate,
            tint = MaterialTheme.colorScheme.primary,
            title = "Update MacRemote Host",
            message = "Window needs the latest MacRemote Host on your Mac.",
        )
    }
}

@Composable
private fun WindowContent(
    stream: WindowStream,
    contentPadding: PaddingValues,
    isFullScreen: Boolean,
    onFullScreenChange: (Boolean) -> Unit,
) {
    val client = LocalRemoteClient.current
    val settings = LocalRemoteSettings.current
    val haptics = rememberHaptics()
    val ws by stream.state.collectAsState()
    val viewerState = rememberWindowViewerState()

    var mode by rememberSaveable { mutableStateOf(WindowInteractionMode.VIEW) }
    var chromeVisible by remember { mutableStateOf(true) }
    var showsTrackpad by rememberSaveable { mutableStateOf(false) }
    var isTyping by remember { mutableStateOf(false) }
    var modifiers by remember { mutableStateOf(emptySet<KeyModifier>()) }
    var typed by remember { mutableStateOf("") }
    var isDragging by remember { mutableStateOf(false) }

    ImmersiveMode(isFullScreen)
    KeepScreenOn(ws.phase == WindowPhase.Streaming)
    BackHandler(enabled = isFullScreen) { onFullScreenChange(false) }
    LaunchedEffect(isFullScreen) { chromeVisible = true }
    EndTypingWhenImeHides(isTyping) { isTyping = false }

    val density = LocalDensity.current
    val layoutDirection = LocalLayoutDirection.current
    val imeBottom = with(density) { WindowInsets.ime.getBottom(density).toDp() }
    val viewerPadding = if (isFullScreen) PaddingValues(0.dp) else contentPadding
    val chromePadding = if (isFullScreen) {
        val safe = WindowInsets.safeDrawing.asPaddingValues()
        PaddingValues(
            start = safe.calculateStartPadding(layoutDirection),
            end = safe.calculateEndPadding(layoutDirection),
            top = safe.calculateTopPadding() + 8.dp,
            bottom = maxOf(safe.calculateBottomPadding(), imeBottom),
        )
    } else {
        PaddingValues(
            start = contentPadding.calculateStartPadding(layoutDirection),
            end = contentPadding.calculateEndPadding(layoutDirection),
            top = contentPadding.calculateTopPadding() + 8.dp,
            bottom = maxOf(contentPadding.calculateBottomPadding(), imeBottom),
        )
    }

    Box(
        Modifier
            .fillMaxSize()
            .background(if (isFullScreen) Color.Black else Color.Transparent),
    ) {
        // The keyboard slides over the viewer instead of squashing it (which would reset the zoom).
        WindowViewer(
            stream = stream,
            viewerId = "window",
            state = viewerState,
            mode = mode,
            display = ws.currentDisplay,
            snapshot = ws.snapshot,
            isActive = true,
            modifier = Modifier
                .fillMaxSize()
                .padding(viewerPadding)
                .alpha(if (ws.hasFrame || ws.snapshot != null) 1f else 0f),
            onSingleTap = { if (isFullScreen) chromeVisible = !chromeVisible },
            sendCommand = client::send,
        )

        Box(Modifier.fillMaxSize().padding(viewerPadding), contentAlignment = Alignment.Center) {
            StatusOverlay(ws, stream)
        }

        AnimatedVisibility(
            visible = chromeVisible || !isFullScreen,
            enter = fadeIn(tween(250)),
            exit = fadeOut(tween(250)),
        ) {
            Column(
                Modifier
                    .fillMaxSize()
                    .padding(chromePadding)
                    .padding(start = 12.dp, end = 12.dp, bottom = 8.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                TopBar(
                    ws = ws,
                    stream = stream,
                    isFullScreen = isFullScreen,
                    onToggleStats = { settings.windowShowsStats = !settings.windowShowsStats },
                    onToggleFullScreen = {
                        haptics.selection()
                        onFullScreenChange(!isFullScreen)
                    },
                )
                AnimatedVisibility(settings.windowShowsStats, enter = fadeIn(), exit = fadeOut()) {
                    StatsPanel(ws)
                }
                Spacer(Modifier.weight(1f))
                AnimatedVisibility(
                    visible = showsTrackpad,
                    enter = slideInVertically { it / 2 } + fadeIn(),
                    exit = slideOutVertically { it / 2 } + fadeOut(),
                ) {
                    CompactTrackpad(isDragging) { isDragging = it }
                }
                AnimatedVisibility(
                    visible = isTyping,
                    enter = slideInVertically { it / 2 } + fadeIn(),
                    exit = slideOutVertically { it / 2 } + fadeOut(),
                ) {
                    TypingStrip(typed, isTyping) { typed = "" }
                }
                ControlBar(
                    ws = ws,
                    stream = stream,
                    viewerState = viewerState,
                    mode = mode,
                    onModeChange = {
                        if (it != mode) haptics.selection()
                        mode = it
                    },
                    showsTrackpad = showsTrackpad,
                    onToggleTrackpad = {
                        haptics.selection()
                        showsTrackpad = !showsTrackpad
                    },
                    isTyping = isTyping,
                    onToggleTyping = {
                        haptics.selection()
                        isTyping = !isTyping
                    },
                    showsStats = settings.windowShowsStats,
                    onToggleStats = { settings.windowShowsStats = !settings.windowShowsStats },
                )
            }
        }

        KeyCapture(
            isActive = isTyping,
            onText = { text ->
                modifiers = RemoteTyping.send(text, modifiers, client::send) { typed = RemoteTyping.appending(it, typed) }
            },
            onDelete = {
                if (typed.isNotEmpty()) typed = typed.dropLast(1)
                client.send(RemoteCommand.Key(MacKeyCode.DELETE, modifiers))
            },
            modifier = Modifier
                .size(1.dp)
                .alpha(0.01f)
                .clearAndSetSemantics {},
        )
    }
}

@Composable
private fun StatusOverlay(ws: WindowUiState, stream: WindowStream) {
    val phase = ws.phase
    when {
        phase is WindowPhase.Paused -> StatusCard(Icons.Rounded.PauseCircle, RemoteColors.Orange, "Paused", phase.reason)
        phase is WindowPhase.Failed -> {
            val permission = phase.error.code == WindowErrorCode.PERMISSION_DENIED
            StatusCard(
                icon = if (permission) Icons.AutoMirrored.Rounded.ScreenShare else Icons.Rounded.Warning,
                tint = if (permission) RemoteColors.Purple else RemoteColors.Orange,
                title = if (permission) "Allow Screen Recording on your Mac" else "Can’t show the screen",
                message = if (permission) {
                    "On the Mac, open System Settings › Privacy & Security › Screen & System Audio Recording and turn on " +
                        "MacRemote Host. It’s only used while Window is open, and nothing is recorded."
                } else {
                    phase.error.message
                },
                action = "Try Again" to { stream.retry() },
            )
        }
        phase == WindowPhase.Idle && ws.stoppedOnMac -> StatusCard(
            icon = Icons.Rounded.VisibilityOff,
            tint = RemoteColors.Purple,
            title = "Stopped on your Mac",
            message = "Screen sharing was turned off from the Mac’s menu bar.",
            action = "Resume" to { stream.togglePause() },
        )
        phase == WindowPhase.Idle && ws.isPausedByUser -> StatusCard(
            icon = Icons.Rounded.PauseCircle,
            tint = MaterialTheme.colorScheme.onSurfaceVariant,
            title = "Viewing paused",
            message = "Your Mac’s screen isn’t being shared.",
            action = "Resume" to { stream.togglePause() },
        )
        !ws.hasFrame && (phase == WindowPhase.Starting || phase == WindowPhase.Idle) -> Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(14.dp),
            modifier = Modifier.semantics(mergeDescendants = true) {},
        ) {
            CircularProgressIndicator(color = MaterialTheme.colorScheme.primary)
            Text(
                "Connecting to your Mac’s screen…",
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
}

/** Centered message over the viewer. */
@Composable
private fun StatusCard(
    icon: ImageVector,
    tint: Color,
    title: String,
    message: String,
    action: Pair<String, () -> Unit>? = null,
) {
    Column(
        modifier = Modifier
            .padding(24.dp)
            .widthIn(max = 360.dp)
            .glass(RoundedCornerShape(28.dp), MaterialTheme.colorScheme.surface.copy(alpha = 0.55f))
            .padding(24.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(12.dp),
            modifier = Modifier.semantics(mergeDescendants = true) {},
        ) {
            Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(44.dp))
            Text(title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
            Text(
                message,
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                textAlign = TextAlign.Center,
            )
        }
        if (action != null) {
            Button(
                onClick = action.second,
                shape = RoundedCornerShape(percent = 50),
                colors = ButtonDefaults.buttonColors(containerColor = RemoteColors.Indigo, contentColor = Color.White),
                modifier = Modifier.heightIn(min = 44.dp),
            ) {
                Text(action.first, style = MaterialTheme.typography.titleSmall)
            }
        }
    }
}

// endregion

// region Bars

@Composable
private fun TopBar(
    ws: WindowUiState,
    stream: WindowStream,
    isFullScreen: Boolean,
    onToggleStats: () -> Unit,
    onToggleFullScreen: () -> Unit,
) {
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        // Narrow phones: the Mac chip and the display picker shrink to icons so the LIVE badge never wraps.
        val compact = maxWidth < 440.dp
        Row(
            modifier = Modifier.fillMaxWidth().height(ChipHeight),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Row(
                modifier = Modifier.weight(1f),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                ConnectionPill(
                    Modifier
                        .height(ChipHeight)
                        .weight(1f, fill = false),
                    compact = compact,
                )
                val label = ws.qualityLabel
                if (label != null) LiveBadge(ws, label, onClick = onToggleStats)
            }
            DisplayPicker(ws, stream, compact = compact)
            RoundBarButton(
                icon = if (isFullScreen) Icons.Rounded.FullscreenExit else Icons.Rounded.Fullscreen,
                contentDescription = if (isFullScreen) "Exit full screen" else "Full screen",
                size = ChipHeight,
                onClick = onToggleFullScreen,
            )
        }
    }
}

private fun qualityColor(quality: WindowQuality): Color = when (quality) {
    WindowQuality.GOOD -> RemoteColors.Green
    WindowQuality.FAIR -> Color(0xFFFFD60A)
    WindowQuality.POOR -> RemoteColors.Red
}

/** "LIVE" with the stream quality and a sparkline of the real decoded frame rate. Opens the stream details. */
@Composable
private fun LiveBadge(ws: WindowUiState, label: String, onClick: () -> Unit) {
    val color = qualityColor(ws.quality)
    val latency = ws.hostStats?.latencyMilliseconds?.let { "${it.toInt()} milliseconds latency" }
    val description = buildString {
        append("Live, ").append(label)
        append(", decoding ${ws.decodeFps.toInt()} frames per second")
        if (latency != null) append(", ").append(latency)
    }
    Row(
        modifier = Modifier
            .height(ChipHeight)
            .glass(RoundedCornerShape(percent = 50))
            .clickable(role = Role.Button, onClickLabel = "Show stream details", onClick = onClick)
            .clearAndSetSemantics {
                contentDescription = description
                role = Role.Button
            }
            .padding(horizontal = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        Box(Modifier.size(6.dp).background(RemoteColors.Red, CircleShape))
        Text(
            "LIVE",
            color = RemoteColors.Red,
            fontSize = 11.sp,
            fontWeight = FontWeight.Black,
            maxLines = 1,
            softWrap = false,
        )
        Text(
            label,
            style = MaterialTheme.typography.labelMedium.copy(fontFeatureSettings = "tnum"),
            fontWeight = FontWeight.SemiBold,
            maxLines = 1,
            softWrap = false,
        )
        Sparkline(ws.history.decodeFps, color, Modifier.size(width = 26.dp, height = 12.dp))
    }
}

/**
 * A tiny line chart of real samples, scaled from 0 to the largest value, so a steady stream draws a
 * truly flat line. Draws nothing until there are two samples.
 */
@Composable
private fun Sparkline(values: List<Float>, color: Color, modifier: Modifier = Modifier) {
    Canvas(modifier.clearAndSetSemantics {}) {
        if (values.size < 2) return@Canvas
        val max = values.max()
        val stroke = 1.5.dp.toPx()
        val top = stroke / 2f
        val usable = size.height - stroke
        val step = size.width / (values.size - 1).coerceAtLeast(1)
        val path = Path()
        values.forEachIndexed { index, raw ->
            val v = raw.coerceAtLeast(0f)
            val fraction = if (max > 0f) v / max else 0f
            val point = Offset(index * step, top + usable * (1f - fraction))
            if (index == 0) path.moveTo(point.x, point.y) else path.lineTo(point.x, point.y)
        }
        drawPath(path, color, style = Stroke(width = stroke, cap = StrokeCap.Round, join = StrokeJoin.Round))
    }
}

/** Switches which Mac display is shown. Only appears when the Mac has more than one. */
@Composable
private fun DisplayPicker(ws: WindowUiState, stream: WindowStream, compact: Boolean) {
    if (ws.displays.size <= 1) return
    var open by remember { mutableStateOf(false) }
    val haptics = rememberHaptics()
    val current = ws.currentDisplay?.id ?: ws.displays.firstOrNull { it.isMain }?.id
    val currentName = ws.displays.firstOrNull { it.id == current }?.name ?: "unknown"
    Box {
        Row(
            modifier = Modifier
                .height(ChipHeight)
                .glass(RoundedCornerShape(percent = 50))
                .clickable(role = Role.Button, onClickLabel = "Choose another display") { open = true }
                .clearAndSetSemantics {
                    contentDescription = "Display: $currentName. Choose another display"
                    role = Role.Button
                }
                .padding(horizontal = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(5.dp),
        ) {
            Icon(Icons.Rounded.DesktopMac, contentDescription = null, modifier = Modifier.size(18.dp))
            if (!compact) {
                Text(
                    currentName,
                    style = MaterialTheme.typography.labelMedium,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.widthIn(max = 110.dp),
                )
            }
            Icon(
                Icons.Rounded.UnfoldMore,
                contentDescription = null,
                modifier = Modifier.size(14.dp),
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            for (display in ws.displays) {
                DropdownMenuItem(
                    text = {
                        Text(
                            "${display.name} · ${display.pixelWidth}×${display.pixelHeight}",
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    },
                    leadingIcon = { Icon(if (display.isMain) Icons.Rounded.LaptopMac else Icons.Rounded.DesktopMac, contentDescription = null) },
                    trailingIcon = if (display.id == current) {
                        { Icon(Icons.Rounded.Check, contentDescription = "Selected") }
                    } else {
                        null
                    },
                    onClick = {
                        open = false
                        haptics.selection()
                        stream.select(display)
                    },
                )
            }
        }
    }
}

@Composable
private fun RoundBarButton(
    icon: ImageVector,
    contentDescription: String,
    size: Dp = BarButtonSize,
    isOn: Boolean = false,
    onClick: () -> Unit,
) {
    GlassTile(
        onClick = onClick,
        modifier = Modifier
            .size(size)
            .semantics { if (isOn) stateDescription = "On" },
        shape = CircleShape,
        tint = if (isOn) RemoteColors.Indigo.copy(alpha = 0.85f) else Color.Transparent,
        haptic = null,
        contentDescription = contentDescription,
    ) {
        Icon(icon, contentDescription = null, modifier = Modifier.size(22.dp), tint = if (isOn) Color.White else MaterialTheme.colorScheme.onSurface)
    }
}

@Composable
private fun ControlBar(
    ws: WindowUiState,
    stream: WindowStream,
    viewerState: WindowViewerState,
    mode: WindowInteractionMode,
    onModeChange: (WindowInteractionMode) -> Unit,
    showsTrackpad: Boolean,
    onToggleTrackpad: () -> Unit,
    isTyping: Boolean,
    onToggleTyping: () -> Unit,
    showsStats: Boolean,
    onToggleStats: () -> Unit,
) {
    Row(
        modifier = Modifier.fillMaxWidth().height(BarButtonSize),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        ModeToggle(mode, onModeChange, Modifier.weight(1f).widthIn(max = 220.dp))
        RoundBarButton(
            Icons.Rounded.TouchApp,
            if (showsTrackpad) "Hide trackpad" else "Show trackpad",
            isOn = showsTrackpad,
            onClick = onToggleTrackpad,
        )
        RoundBarButton(
            Icons.Rounded.Keyboard,
            if (isTyping) "Hide keyboard" else "Show keyboard",
            isOn = isTyping,
            onClick = onToggleTyping,
        )
        AnimatedVisibility(viewerState.isZoomed, enter = scaleIn() + fadeIn(), exit = scaleOut() + fadeOut()) {
            RoundBarButton(Icons.Rounded.ZoomOutMap, "Fit to screen", onClick = { viewerState.fit() })
        }
        OverflowMenu(ws, stream, viewerState, showsStats, onToggleStats)
    }
}

/** View / Control: whether touches zoom and pan, or click and move the Mac pointer. */
@Composable
private fun ModeToggle(mode: WindowInteractionMode, onChange: (WindowInteractionMode) -> Unit, modifier: Modifier = Modifier) {
    BoxWithConstraints(modifier) {
        val showsLabels = maxWidth >= 168.dp
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .height(BarButtonSize)
                .glass(RoundedCornerShape(percent = 50))
                .padding(3.dp)
                .semantics { contentDescription = "Touch mode. View zooms and pans. Control clicks where you tap." },
            horizontalArrangement = Arrangement.spacedBy(3.dp),
        ) {
            for ((value, title, icon) in listOf(
                Triple(WindowInteractionMode.VIEW, "View", Icons.Rounded.Visibility),
                Triple(WindowInteractionMode.CONTROL, "Control", Icons.Rounded.AdsClick),
            )) {
                val selected = value == mode
                val background by animateColorAsState(
                    if (selected) RemoteColors.Indigo.copy(alpha = 0.85f) else Color.Transparent,
                    animationSpec = tween(200),
                    label = "modeSegment",
                )
                Row(
                    modifier = Modifier
                        .weight(1f)
                        .fillMaxSize()
                        .clip(RoundedCornerShape(percent = 50))
                        .background(background)
                        .clickable(role = Role.Tab) { onChange(value) }
                        .clearAndSetSemantics {
                            contentDescription = title
                            role = Role.Tab
                            stateDescription = if (selected) "Selected" else "Not selected"
                        },
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.Center,
                ) {
                    val tint = if (selected) Color.White else MaterialTheme.colorScheme.onSurface
                    Icon(icon, contentDescription = null, modifier = Modifier.size(18.dp), tint = tint)
                    if (showsLabels) {
                        Spacer(Modifier.width(6.dp))
                        Text(title, style = MaterialTheme.typography.labelLarge, color = tint, maxLines = 1, softWrap = false)
                    }
                }
            }
        }
    }
}

@Composable
private fun OverflowMenu(
    ws: WindowUiState,
    stream: WindowStream,
    viewerState: WindowViewerState,
    showsStats: Boolean,
    onToggleStats: () -> Unit,
) {
    var open by remember { mutableStateOf(false) }
    Box {
        RoundBarButton(Icons.Rounded.MoreHoriz, "More viewer options", onClick = { open = true })
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            DropdownMenuItem(
                text = { Text("Zoom In") },
                leadingIcon = { Icon(Icons.Rounded.ZoomIn, contentDescription = null) },
                onClick = { open = false; viewerState.zoomIn() },
            )
            DropdownMenuItem(
                text = { Text("Zoom Out") },
                leadingIcon = { Icon(Icons.Rounded.ZoomOut, contentDescription = null) },
                onClick = { open = false; viewerState.zoomOut() },
            )
            DropdownMenuItem(
                text = { Text("Fit to Screen") },
                leadingIcon = { Icon(Icons.Rounded.ZoomOutMap, contentDescription = null) },
                onClick = { open = false; viewerState.fit() },
            )
            if (ws.displays.size > 1) {
                HorizontalDivider()
                Text(
                    "Display",
                    style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp),
                )
                for (display in ws.displays) {
                    val selected = display.id == ws.currentDisplay?.id
                    DropdownMenuItem(
                        text = { Text(display.name, maxLines = 1, overflow = TextOverflow.Ellipsis) },
                        leadingIcon = { Icon(if (display.isMain) Icons.Rounded.LaptopMac else Icons.Rounded.DesktopMac, contentDescription = null) },
                        trailingIcon = if (selected) {
                            { Icon(Icons.Rounded.Check, contentDescription = "Selected") }
                        } else {
                            null
                        },
                        onClick = { open = false; stream.select(display) },
                    )
                }
            }
            HorizontalDivider()
            DropdownMenuItem(
                text = { Text(if (ws.isPausedByUser) "Resume Viewing" else "Pause Viewing") },
                leadingIcon = { Icon(if (ws.isPausedByUser) Icons.Rounded.PlayArrow else Icons.Rounded.Pause, contentDescription = null) },
                onClick = { open = false; stream.togglePause() },
            )
            DropdownMenuItem(
                text = { Text("Stream Details") },
                leadingIcon = { Icon(Icons.AutoMirrored.Rounded.Help, contentDescription = null) },
                trailingIcon = {
                    Icon(
                        if (showsStats) Icons.Rounded.CheckBox else Icons.Rounded.CheckBoxOutlineBlank,
                        contentDescription = if (showsStats) "On" else "Off",
                    )
                },
                onClick = { open = false; onToggleStats() },
            )
        }
    }
}

/** A compact trackpad over the viewer. Same gestures as the Trackpad tab, without page swipes. */
@Composable
private fun CompactTrackpad(isDragging: Boolean, onDragChange: (Boolean) -> Unit) {
    val tint by animateColorAsState(
        if (isDragging) RemoteColors.Indigo.copy(alpha = 0.2f) else Color.Transparent,
        animationSpec = tween(250),
        label = "compactTrackpadTint",
    )
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .height(170.dp)
            .glass(RoundedCornerShape(26.dp), tint.compositeOverSurface())
            .trackpadGestures(onDragChange = onDragChange, swipeBetweenPages = false)
            .semantics { contentDescription = "Trackpad. Move one finger to move the pointer. Tap to click. Two fingers scroll." },
        contentAlignment = Alignment.Center,
    ) {
        if (!isDragging) {
            Text("Trackpad", style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.6f))
        }
    }
}

/** Glass over a live video is hard to see; give overlays a little body. */
@Composable
private fun Color.compositeOverSurface(): Color =
    if (alpha > 0f) this else MaterialTheme.colorScheme.surface.copy(alpha = 0.35f)

@Composable
private fun TypingStrip(typed: String, isTyping: Boolean, onClear: () -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 48.dp)
            .glass(RoundedCornerShape(18.dp), MaterialTheme.colorScheme.surface.copy(alpha = 0.35f))
            .padding(start = 14.dp, end = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        TypingPreview(
            text = typed,
            isTyping = isTyping,
            placeholder = "Type to send keys to your Mac",
            maxLines = 1,
            style = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace),
            modifier = Modifier.weight(1f).padding(vertical = 12.dp),
        )
        if (typed.isNotEmpty()) {
            // Clears only this preview; nothing is deleted on the Mac.
            IconButton(onClick = onClear) {
                Icon(Icons.Rounded.Cancel, contentDescription = "Clear typed text preview", tint = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}

// endregion

// region Stats

/** Stream details: real numbers from the Mac's stats and this phone's decoder, with rolling sparklines. */
@Composable
private fun StatsPanel(ws: WindowUiState) {
    val stats = ws.hostStats
    val history = ws.history
    val accent = qualityColor(ws.quality)
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .glass(RoundedCornerShape(16.dp), MaterialTheme.colorScheme.surface.copy(alpha = 0.45f))
            .padding(12.dp),
        verticalArrangement = Arrangement.spacedBy(3.dp),
    ) {
        StatRow("Resolution", stats?.let { "${it.width}×${it.height}" } ?: "-")
        StatRow("Mode", ws.info?.mode?.replaceFirstChar { it.titlecase(Locale.getDefault()) } ?: "-")
        StatRow("Capture / Encode", stats?.let { "${it.captureFps.toInt()} / ${it.encodeFps.toInt()} fps" } ?: "-", history.captureFps, accent)
        StatRow("Decode", "${ws.decodeFps.toInt()} fps", history.decodeFps, accent)
        StatRow("Bitrate", stats?.let { rate(it.bitrate) } ?: "-", history.bitrate, accent)
        StatRow("Delivered", stats?.let { rate(it.estimatedBandwidth) } ?: "-")
        StatRow("Latency", stats?.let { "${it.latencyMilliseconds.toInt()} ms" } ?: "-", history.latency, accent)
        StatRow("Skipped / Dropped", "${stats?.skippedFrames ?: 0} / ${ws.droppedFrames}")
    }
}

@Composable
private fun StatRow(title: String, value: String, samples: List<Float>? = null, color: Color = RemoteColors.Green) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier
            .fillMaxWidth()
            .semantics(mergeDescendants = true) {},
    ) {
        Text(
            title,
            style = MaterialTheme.typography.labelSmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.width(118.dp),
            maxLines = 1,
        )
        Text(
            value,
            style = MaterialTheme.typography.labelSmall.copy(fontFeatureSettings = "tnum"),
            fontWeight = FontWeight.SemiBold,
            modifier = Modifier.weight(1f),
            maxLines = 1,
        )
        if (samples != null) Sparkline(samples, color, Modifier.size(width = 64.dp, height = 14.dp))
    }
}

private fun rate(bits: Int): String =
    if (bits >= 1_000_000) String.format(Locale.US, "%.1f Mb/s", bits / 1_000_000.0) else "${bits / 1000} kb/s"

// endregion

// region Trackpad tab preview

/** The Mac's live screen above the trackpad, pinch-to-zoom like Window, so you can watch the pointer as you move it. */
@Composable
internal fun TrackpadScreenPreview() {
    val client = LocalRemoteClient.current
    val stream = client.window
    val ws by stream.state.collectAsState()
    val viewerState = rememberWindowViewerState()
    val display = ws.currentDisplay
    val ratio = display?.let { it.pointWidth.toFloat() / it.pointHeight.coerceAtLeast(1) } ?: (16f / 10f)
    val maxHeight = (LocalConfiguration.current.screenHeightDp * 0.42f).dp
    Box(Modifier.fillMaxWidth().heightIn(max = maxHeight), contentAlignment = Alignment.Center) {
        // The card takes the display's exact shape, so the screen fills it edge to edge with no bars.
        Box(
            Modifier
                .aspectRatio(ratio)
                .glass(RoundedCornerShape(20.dp))
                .clip(RoundedCornerShape(20.dp)),
        ) {
            WindowViewer(
                stream = stream,
                viewerId = "trackpad",
                state = viewerState,
                mode = WindowInteractionMode.VIEW,
                display = display,
                snapshot = ws.snapshot,
                isActive = true,
                modifier = Modifier
                    .fillMaxSize()
                    .alpha(if (ws.hasFrame || ws.snapshot != null) 1f else 0f),
                sendCommand = client::send,
            )
            Box(Modifier.align(Alignment.TopEnd).padding(8.dp)) {
                DisplayPicker(ws, stream, compact = true)
            }
            if (!ws.hasFrame && ws.snapshot == null) {
                val phase = ws.phase
                Box(Modifier.fillMaxSize().padding(16.dp), contentAlignment = Alignment.Center) {
                    when {
                        phase is WindowPhase.Failed -> Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Icon(Icons.Rounded.Warning, contentDescription = null, tint = RemoteColors.Orange, modifier = Modifier.size(18.dp))
                            Text(
                                if (phase.error.code == WindowErrorCode.PERMISSION_DENIED) "Allow Screen Recording on your Mac" else phase.error.message,
                                style = MaterialTheme.typography.bodySmall,
                                textAlign = TextAlign.Center,
                            )
                        }
                        ws.stoppedOnMac || ws.isPausedByUser -> Text(
                            if (ws.stoppedOnMac) "Stopped on your Mac" else "Viewing paused",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                        else -> CircularProgressIndicator(color = MaterialTheme.colorScheme.primary, modifier = Modifier.size(28.dp))
                    }
                }
            }
        }
    }
}

// endregion
