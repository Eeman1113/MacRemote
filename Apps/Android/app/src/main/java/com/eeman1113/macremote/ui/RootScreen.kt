package com.eeman1113.macremote.ui

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.MutableTransitionState
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Devices
import androidx.compose.material.icons.rounded.Keyboard
import androidx.compose.material.icons.rounded.LaptopMac
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.PlayCircle
import androidx.compose.material.icons.rounded.SkipNext
import androidx.compose.material.icons.rounded.TouchApp
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.material.icons.rounded.DesktopWindows
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.NavigationBarItemDefaults
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.compositeOver
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.DialogWindowProvider
import androidx.compose.ui.platform.LocalView
import android.view.Gravity
import com.eeman1113.macremote.client.LocalRemoteClient
import com.eeman1113.macremote.client.Phase
import com.eeman1113.macremote.protocol.RemoteCommand

enum class RemoteTab(val label: String, val icon: ImageVector) {
    MEDIA("Media", Icons.Rounded.PlayCircle),
    TRACKPAD("Trackpad", Icons.Rounded.TouchApp),
    KEYBOARD("Keyboard", Icons.Rounded.Keyboard),
    CONTROLS("Controls", Icons.Rounded.Tune),
    WINDOW("Window", Icons.Rounded.DesktopWindows),
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun RootScreen() {
    val client = LocalRemoteClient.current
    val state = rememberClientState()
    var selection by rememberSaveable { mutableStateOf(RemoteTab.MEDIA) }
    val haptics = rememberHaptics()
    /** The Mac picker and settings, as a sheet over the current tab (opened from the Mac pill and "Choose a Mac"). */
    var showsMacs by rememberSaveable { mutableStateOf(false) }
    /** The Trackpad tab shows the live screen when you come to it from Window. */
    var trackpadShowsScreen by rememberSaveable { mutableStateOf(false) }
    var windowFullScreen by remember { mutableStateOf(false) }
    /** Send to Mac: the transfer sheet opens whenever files are queued (shared, or picked on Controls). */
    val transfers = rememberFileTransfers()
    var showsTransfers by rememberSaveable { mutableStateOf(false) }
    var presentedTransfers by rememberSaveable { mutableStateOf(0) }
    LaunchedEffect(transfers.presentRequest) {
        if (transfers.presentRequest > presentedTransfers) {
            presentedTransfers = transfers.presentRequest
            showsMacs = false
            showsTransfers = true
        }
    }

    // Close the picker once a Mac connects from it.
    LaunchedEffect(state.connectedHostId) {
        if (state.connectedHostId != null) showsMacs = false
    }

    val fullScreen = windowFullScreen && selection == RemoteTab.WINDOW
    val showsMiniPlayer = state.isConnected && state.hostState?.nowPlaying != null && selection != RemoteTab.MEDIA && !fullScreen
    val chooseMac = { showsMacs = true }

    CompositionLocalProvider(LocalOpenMacs provides chooseMac) {
    RemoteBackground {
        Scaffold(
            containerColor = Color.Transparent,
            contentColor = MaterialTheme.colorScheme.onBackground,
            bottomBar = {
                if (!fullScreen) Column {
                    AnimatedVisibility(
                        visible = showsMiniPlayer,
                        enter = expandVertically(expandFrom = Alignment.Bottom) + fadeIn(),
                        exit = shrinkVertically(shrinkTowards = Alignment.Bottom) + fadeOut(),
                    ) {
                        MiniPlayer(onOpen = { selection = RemoteTab.MEDIA })
                    }
                    RemoteNavigationBar(selection) { tab ->
                        if (tab != selection) haptics.selection()
                        if (selection == RemoteTab.WINDOW && tab == RemoteTab.TRACKPAD) trackpadShowsScreen = true
                        selection = tab
                    }
                }
            },
        ) { innerPadding ->
            Box(Modifier.fillMaxSize()) {
                AnimatedContent(
                    targetState = selection,
                    transitionSpec = { fadeIn(tween(220, delayMillis = 60)) togetherWith fadeOut(tween(120)) },
                    label = "tabContent",
                ) { tab ->
                    when (tab) {
                        RemoteTab.MEDIA -> MediaScreen(innerPadding, onChooseMac = chooseMac)
                        RemoteTab.TRACKPAD -> TrackpadScreen(
                            innerPadding,
                            onChooseMac = chooseMac,
                            showsScreen = trackpadShowsScreen,
                            onShowsScreenChange = { trackpadShowsScreen = it },
                        )
                        RemoteTab.KEYBOARD -> KeyboardScreen(innerPadding, onChooseMac = chooseMac)
                        RemoteTab.CONTROLS -> ControlsScreen(innerPadding, onChooseMac = chooseMac)
                        RemoteTab.WINDOW -> WindowScreen(
                            innerPadding,
                            onChooseMac = chooseMac,
                            isFullScreen = windowFullScreen,
                            onFullScreenChange = { windowFullScreen = it },
                        )
                    }
                }

                NoticeOverlay(state.notice)

                if (!showsTransfers && transfers.isActive && !fullScreen) {
                    TransferPill(
                        transfers,
                        onClick = { showsTransfers = true },
                        modifier = Modifier
                            .align(Alignment.BottomCenter)
                            .padding(innerPadding)
                            .padding(bottom = 12.dp),
                    )
                }
            }
        }
    }

    if (showsMacs) {
        ModalBottomSheet(
            onDismissRequest = { showsMacs = false },
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
            containerColor = MaterialTheme.colorScheme.surfaceContainer,
        ) {
            MacsScreen(PaddingValues(0.dp))
        }
    }

    if (showsTransfers && !showsMacs) {
        ModalBottomSheet(
            onDismissRequest = { showsTransfers = false },
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
            containerColor = MaterialTheme.colorScheme.surfaceContainer,
        ) {
            TransferSheet(onDone = {
                showsTransfers = false
                if (!transfers.isActive) client.files.clearFinished()
            })
        }
    }
    }

    val pairing = state.phase as? Phase.Pairing
    if (pairing != null) {
        PairingDialog(
            hostName = pairing.hostName,
            code = pairing.code,
            confirmed = pairing.confirmed,
            onConfirm = {
                haptics.confirm()
                client.confirmPairingCode()
            },
            onCancel = { client.disconnect() },
        )
    }
}

@Composable
private fun RemoteNavigationBar(selection: RemoteTab, onSelect: (RemoteTab) -> Unit) {
    val dark = LocalGlassStyle.current.isDark
    val barColor = if (dark) Color(0xFF0B0B14).copy(alpha = 0.78f) else Color.White.copy(alpha = 0.78f)
    Box {
        NavigationBar(containerColor = barColor, tonalElevation = 0.dp) {
            for (tab in RemoteTab.entries) {
                NavigationBarItem(
                    selected = tab == selection,
                    onClick = { onSelect(tab) },
                    icon = { Icon(tab.icon, contentDescription = null) },
                    label = { Text(tab.label, maxLines = 1) },
                    colors = NavigationBarItemDefaults.colors(
                        selectedIconColor = MaterialTheme.colorScheme.primary,
                        selectedTextColor = MaterialTheme.colorScheme.primary,
                        indicatorColor = MaterialTheme.colorScheme.primary.copy(alpha = 0.18f),
                        unselectedIconColor = MaterialTheme.colorScheme.onSurfaceVariant,
                        unselectedTextColor = MaterialTheme.colorScheme.onSurfaceVariant,
                    ),
                )
            }
        }
        // Hairline on top of the bar, like a glass edge.
        Box(
            Modifier
                .fillMaxWidth()
                .height(1.dp)
                .background(LocalGlassStyle.current.borderTop.copy(alpha = 0.5f)),
        )
    }
}

@Composable
private fun NoticeOverlay(notice: String?) {
    // Keep the last text around so the banner can animate out with its content.
    val last = remember { mutableStateOf("") }
    if (notice != null) SideEffect { last.value = notice }
    val text = notice ?: last.value

    Box(
        modifier = Modifier
            .fillMaxWidth()
            .statusBarsPadding()
            .padding(top = 8.dp),
        contentAlignment = Alignment.TopCenter,
    ) {
        AnimatedVisibility(
            visible = notice != null,
            enter = slideInVertically(spring(dampingRatio = 0.7f, stiffness = Spring.StiffnessMediumLow)) { -it * 2 } + fadeIn(),
            exit = slideOutVertically(tween(250)) { -it * 2 } + fadeOut(tween(250)),
        ) {
            NoticeBanner(text)
        }
    }
}

/** Compact player shown above the navigation bar on the other tabs. */
@Composable
private fun MiniPlayer(onOpen: () -> Unit) {
    val client = LocalRemoteClient.current
    val state = rememberClientState()
    val track = state.hostState?.nowPlaying
    val haptics = rememberHaptics()

    Row(
        modifier = Modifier
            .padding(horizontal = 12.dp, vertical = 8.dp)
            .fillMaxWidth()
            .glass(RoundedCornerShape(percent = 50), MaterialTheme.colorScheme.surface.copy(alpha = 0.6f))
            .clickable(onClick = onOpen)
            .padding(start = 10.dp, end = 6.dp, top = 6.dp, bottom = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Box(
            modifier = Modifier
                .size(36.dp)
                .clip(RoundedCornerShape(9.dp))
                .background(MaterialTheme.colorScheme.onSurface.copy(alpha = 0.08f)),
            contentAlignment = Alignment.Center,
        ) {
            val artwork = state.artwork
            if (artwork != null) {
                val image = remember(artwork.id) { artwork.bitmap.asImageBitmap() }
                Image(image, contentDescription = null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
            } else {
                Icon(Icons.Rounded.MusicNote, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
        Column(Modifier.weight(1f)) {
            Text(
                track?.title ?: "Not Playing",
                style = MaterialTheme.typography.titleSmall,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            track?.artist?.takeIf { it.isNotEmpty() }?.let {
                Text(
                    it,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        val playing = track?.isPlaying == true
        IconButton(onClick = {
            haptics.light()
            client.send(RemoteCommand.PlayPause)
        }) {
            AnimatedContent(targetState = playing, label = "miniPlayPause") { isPlaying ->
                Icon(
                    if (isPlaying) Icons.Rounded.Pause else Icons.Rounded.PlayArrow,
                    contentDescription = if (isPlaying) "Pause" else "Play",
                    modifier = Modifier.size(28.dp),
                )
            }
        }
        IconButton(onClick = {
            haptics.light()
            client.send(RemoteCommand.NextTrack)
        }) {
            Icon(Icons.Rounded.SkipNext, contentDescription = "Next", modifier = Modifier.size(28.dp))
        }
    }
}

/**
 * Shown while pairing: the code to compare and the confirmation button. It can only be closed
 * with its buttons (no back, swipe or outside tap), like the iOS sheet with interactive dismiss off.
 */
@Composable
private fun PairingDialog(
    hostName: String,
    code: String?,
    confirmed: Boolean,
    onConfirm: () -> Unit,
    onCancel: () -> Unit,
) {
    Dialog(
        onDismissRequest = {},
        properties = DialogProperties(
            dismissOnBackPress = false,
            dismissOnClickOutside = false,
            usePlatformDefaultWidth = false,
        ),
    ) {
        // Anchor the dialog window to the bottom so it reads as a sheet.
        val view = LocalView.current
        SideEffect { (view.parent as? DialogWindowProvider)?.window?.setGravity(Gravity.BOTTOM) }
        val appear = remember { MutableTransitionState(false).apply { targetState = true } }
        Box(
            modifier = Modifier.fillMaxSize(),
            contentAlignment = Alignment.BottomCenter,
        ) {
            AnimatedVisibility(
                visibleState = appear,
                enter = slideInVertically(spring(dampingRatio = 0.85f, stiffness = Spring.StiffnessMediumLow)) { it } + fadeIn(),
            ) {
                PairingSheetContent(hostName, code, confirmed, onConfirm, onCancel)
            }
        }
    }
}

@Composable
private fun PairingSheetContent(
    hostName: String,
    code: String?,
    confirmed: Boolean,
    onConfirm: () -> Unit,
    onCancel: () -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    val sheetShape = RoundedCornerShape(topStart = 32.dp, topEnd = 32.dp, bottomStart = 0.dp, bottomEnd = 0.dp)
    val working = code == null || confirmed
    val pulse = rememberInfiniteTransition(label = "pairPulse")
    val pulseAlpha by pulse.animateFloat(1f, 0.4f, infiniteRepeatable(tween(900), RepeatMode.Reverse), label = "pairPulseAlpha")

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(sheetShape)
            .background(
                Brush.verticalGradient(
                    listOf(
                        RemoteColors.Indigo.copy(alpha = 0.22f).compositeOver(colors.surfaceContainerHigh),
                        colors.surfaceContainerHigh,
                    ),
                ),
            )
            .navigationBarsPadding()
            .padding(horizontal = 24.dp)
            .padding(top = 12.dp, bottom = 24.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        // Grabber, for the familiar sheet look.
        Box(
            Modifier
                .size(width = 36.dp, height = 5.dp)
                .background(colors.onSurface.copy(alpha = 0.25f), RoundedCornerShape(percent = 50)),
        )
        Spacer(Modifier.height(24.dp))
        Icon(
            Icons.Rounded.Devices,
            contentDescription = null,
            tint = colors.primary,
            modifier = Modifier
                .size(56.dp)
                .alpha(if (working) pulseAlpha else 1f),
        )
        Spacer(Modifier.height(20.dp))
        Text(
            "Pair with $hostName",
            style = MaterialTheme.typography.headlineSmall,
            fontWeight = FontWeight.Bold,
            textAlign = TextAlign.Center,
        )
        Spacer(Modifier.height(8.dp))
        val subtitle = when {
            code == null -> buildAnnotatedString { append("Connecting…") }
            confirmed -> buildAnnotatedString {
                append("Now click ")
                withStyle(SpanStyle(fontWeight = FontWeight.Bold, color = colors.onSurface)) { append("Pair") }
                append(" on your Mac.")
            }
            else -> buildAnnotatedString { append("Check that your Mac shows the same code.") }
        }
        AnimatedContent(targetState = subtitle, label = "pairSubtitle") {
            Text(
                it,
                style = MaterialTheme.typography.bodyMedium,
                color = colors.onSurfaceVariant,
                textAlign = TextAlign.Center,
            )
        }
        Spacer(Modifier.height(24.dp))

        AnimatedContent(
            targetState = code,
            transitionSpec = { fadeIn(tween(300)) togetherWith fadeOut(tween(150)) },
            contentAlignment = Alignment.Center,
            label = "pairCode",
        ) { current ->
            if (current != null) {
                CodeView(current)
            } else {
                Box(Modifier.height(64.dp), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(color = colors.primary)
                }
            }
        }

        Spacer(Modifier.height(32.dp))

        AnimatedVisibility(visible = code != null && !confirmed) {
            Button(
                onClick = onConfirm,
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(bottom = 12.dp)
                    .heightIn(min = 54.dp),
                shape = RoundedCornerShape(27.dp),
                colors = ButtonDefaults.buttonColors(containerColor = RemoteColors.Indigo, contentColor = Color.White),
            ) {
                Text("Codes Match", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
            }
        }
        OutlinedButton(
            onClick = onCancel,
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 54.dp),
            shape = RoundedCornerShape(27.dp),
        ) {
            Text(
                if (confirmed || code == null) "Cancel" else "Codes Don’t Match",
                style = MaterialTheme.typography.titleMedium,
                color = colors.onSurface,
            )
        }
    }
}

@Composable
private fun CodeView(code: String) {
    Row(
        modifier = Modifier.clearAndSetSemantics {
            contentDescription = "Pairing code " + code.toList().joinToString(" ")
        },
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        code.forEachIndexed { index, digit ->
            if (index == 3) Spacer(Modifier.width(12.dp))
            Box(
                modifier = Modifier
                    .size(width = 44.dp, height = 60.dp)
                    .glass(RoundedCornerShape(14.dp), MaterialTheme.colorScheme.primary.copy(alpha = 0.15f)),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    digit.toString(),
                    fontSize = 34.sp,
                    fontWeight = FontWeight.SemiBold,
                    style = MaterialTheme.typography.headlineLarge.copy(fontFeatureSettings = "tnum"),
                )
            }
        }
    }
}
