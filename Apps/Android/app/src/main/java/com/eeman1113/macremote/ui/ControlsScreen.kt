package com.eeman1113.macremote.ui

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.VolumeMute
import androidx.compose.material.icons.automirrored.rounded.VolumeOff
import androidx.compose.material.icons.automirrored.rounded.VolumeUp
import androidx.compose.material.icons.rounded.Apps
import androidx.compose.material.icons.rounded.Bedtime
import androidx.compose.material.icons.rounded.BrightnessHigh
import androidx.compose.material.icons.rounded.BrightnessLow
import androidx.compose.material.icons.rounded.DesktopAccessDisabled
import androidx.compose.material.icons.rounded.GridView
import androidx.compose.material.icons.rounded.LaptopMac
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.eeman1113.macremote.client.LocalRemoteClient
import com.eeman1113.macremote.protocol.AppInfo
import com.eeman1113.macremote.protocol.RemoteCommand

@Composable
fun ControlsScreen(contentPadding: PaddingValues, onChooseMac: () -> Unit) {
    val client = LocalRemoteClient.current
    val state = rememberClientState()
    if (!state.isConnected) {
        NotConnectedView(onChooseMac = onChooseMac, contentPadding = contentPadding)
        return
    }

    var confirmSleep by remember { mutableStateOf(false) }
    val haptics = rememberHaptics()

    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(contentPadding)
            .verticalScroll(rememberScrollState())
            .padding(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 24.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(20.dp),
    ) {
        ConnectionPill()

        GlassCard("Sound", Icons.AutoMirrored.Rounded.VolumeUp) {
            VolumeControl()
        }

        GlassCard("System", Icons.Rounded.LaptopMac) {
            val muted = state.hostState?.isMuted == true
            val tiles = listOf(
                SystemTileSpec("Brightness −", Icons.Rounded.BrightnessLow) { client.send(RemoteCommand.Brightness(up = false)) },
                SystemTileSpec("Brightness +", Icons.Rounded.BrightnessHigh) { client.send(RemoteCommand.Brightness(up = true)) },
                SystemTileSpec("Display Off", Icons.Rounded.DesktopAccessDisabled) { client.send(RemoteCommand.DisplaySleep) },
                SystemTileSpec("Lock", Icons.Rounded.Lock) { client.send(RemoteCommand.LockScreen) },
                SystemTileSpec("Sleep", Icons.Rounded.Bedtime) { confirmSleep = true },
                SystemTileSpec(
                    "Mute",
                    if (muted) Icons.AutoMirrored.Rounded.VolumeOff else Icons.AutoMirrored.Rounded.VolumeMute,
                ) { client.send(RemoteCommand.ToggleMute) },
            )
            SimpleGrid(items = tiles, columns = 3, horizontalSpacing = 12.dp, verticalSpacing = 12.dp, key = { it.title }) { tile ->
                SystemTile(tile)
            }
        }

        GlassCard("Apps", Icons.Rounded.GridView) {
            AppGrid()
        }

        SendToMacCard()

        if (state.hostState?.canPostEvents == false) {
            PermissionHint()
        }
    }

    if (confirmSleep) {
        AlertDialog(
            onDismissRequest = { confirmSleep = false },
            icon = { Icon(Icons.Rounded.Bedtime, contentDescription = null) },
            title = { Text("Put the Mac to sleep?") },
            text = { Text("You’ll need to wake it from the Mac itself to reconnect.") },
            confirmButton = {
                TextButton(onClick = {
                    confirmSleep = false
                    haptics.confirm()
                    client.send(RemoteCommand.Sleep)
                }) {
                    Text("Sleep", color = MaterialTheme.colorScheme.error, fontWeight = FontWeight.SemiBold)
                }
            },
            dismissButton = {
                TextButton(onClick = { confirmSleep = false }) { Text("Cancel") }
            },
            containerColor = MaterialTheme.colorScheme.surfaceContainerHigh,
        )
    }
}

private class SystemTileSpec(val title: String, val icon: ImageVector, val action: () -> Unit)

@Composable
private fun SystemTile(spec: SystemTileSpec) {
    GlassTile(
        onClick = spec.action,
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 76.dp),
        shape = RoundedCornerShape(20.dp),
        contentDescription = spec.title,
    ) {
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(8.dp),
            modifier = Modifier.padding(horizontal = 6.dp, vertical = 12.dp),
        ) {
            AnimatedContent(targetState = spec.icon, label = "systemIcon") { icon ->
                Icon(icon, contentDescription = null, modifier = Modifier.size(26.dp))
            }
            Text(
                spec.title,
                style = MaterialTheme.typography.labelMedium,
                fontWeight = FontWeight.Medium,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@Composable
private fun AppGrid() {
    val client = LocalRemoteClient.current
    val state = rememberClientState()
    if (state.apps.isEmpty()) {
        Text(
            "No apps yet. Add apps in MacRemote Host › Settings on your Mac.",
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        return
    }
    val frontmost = state.hostState?.frontmostBundleId
    // The app whose long-press menu is open. Older hosts don't build menus, so long-press stays a tap there.
    var menuApp by remember { mutableStateOf<AppInfo?>(null) }
    val supportsMenus = state.supportsAppActions
    SimpleGrid(
        items = state.apps,
        columns = 4,
        horizontalSpacing = 8.dp,
        verticalSpacing = 16.dp,
        key = { it.bundleId },
    ) { app ->
        AppTile(app, isFrontmost = frontmost == app.bundleId, onLongClick = if (supportsMenus) ({ menuApp = app }) else null) {
            client.send(
                if (app.isRunning) RemoteCommand.ActivateApp(app.bundleId) else RemoteCommand.LaunchApp(app.bundleId),
            )
        }
    }
    LaunchedEffect(supportsMenus) { if (!supportsMenus) menuApp = null }
    menuApp?.let { app -> AppActionsSheet(app, onDismiss = { menuApp = null }) }
}

@Composable
private fun AppTile(app: AppInfo, isFrontmost: Boolean, onLongClick: (() -> Unit)?, onClick: () -> Unit) {
    val haptics = rememberHaptics()
    val icon = rememberAppIcon(app)
    val interaction = remember { MutableInteractionSource() }
    val pressed by interaction.collectIsPressedAsState()
    val scale by animateFloatAsState(
        targetValue = when {
            pressed -> 0.9f
            isFrontmost -> 1.08f
            else -> 1f
        },
        animationSpec = spring(dampingRatio = 0.5f, stiffness = Spring.StiffnessMedium),
        label = "appScale",
    )
    val dotColor by animateColorAsState(
        if (app.isRunning) MaterialTheme.colorScheme.onSurface.copy(alpha = 0.7f) else Color.Transparent,
        label = "runningDot",
    )

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .then(
                if (onLongClick != null) {
                    Modifier.combinedClickable(
                        interactionSource = interaction,
                        indication = null,
                        role = Role.Button,
                        onLongClickLabel = "More actions",
                        onLongClick = {
                            haptics.light()
                            onLongClick()
                        },
                        onClick = {
                            haptics.light()
                            onClick()
                        },
                    )
                } else {
                    Modifier.clickable(interactionSource = interaction, indication = null, role = Role.Button) {
                        haptics.light()
                        onClick()
                    }
                },
            )
            .semantics { contentDescription = if (app.isRunning) "${app.name}, running" else app.name }
            .padding(vertical = 4.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Box(
            modifier = Modifier
                .size(52.dp)
                .graphicsLayer {
                    scaleX = scale
                    scaleY = scale
                },
            contentAlignment = Alignment.Center,
        ) {
            if (icon != null) {
                Image(icon, contentDescription = null, filterQuality = FilterQuality.High, modifier = Modifier.fillMaxSize())
            } else {
                Box(
                    Modifier
                        .fillMaxSize()
                        .glass(RoundedCornerShape(12.dp)),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(Icons.Rounded.Apps, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        }
        Text(
            app.name,
            style = MaterialTheme.typography.labelSmall,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        Box(
            Modifier
                .size(4.dp)
                .background(dotColor, CircleShape),
        )
    }
}
