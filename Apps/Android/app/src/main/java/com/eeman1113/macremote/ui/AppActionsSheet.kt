package com.eeman1113.macremote.ui

import android.graphics.BitmapFactory
import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.OpenInNew
import androidx.compose.material.icons.rounded.Apps
import androidx.compose.material.icons.rounded.Cancel
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.PanTool
import androidx.compose.material.icons.rounded.PrivacyTip
import androidx.compose.material.icons.rounded.Public
import androidx.compose.material.icons.rounded.Tab
import androidx.compose.material.icons.rounded.VisibilityOff
import androidx.compose.material.icons.rounded.WebAsset
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.eeman1113.macremote.client.LocalRemoteClient
import com.eeman1113.macremote.protocol.AppAction
import com.eeman1113.macremote.protocol.AppActionSection
import com.eeman1113.macremote.protocol.AppActionStyle
import com.eeman1113.macremote.protocol.AppInfo
import com.eeman1113.macremote.protocol.RemoteCommand
import kotlinx.coroutines.delay

/** Material icons for the SF Symbol names the Mac puts in app actions. */
object AppActionIcons {
    fun icon(systemImage: String?): ImageVector = when (systemImage) {
        "arrow.up.forward.app" -> Icons.AutoMirrored.Rounded.OpenInNew
        "globe" -> Icons.Rounded.Public
        "plus.square.on.square" -> Icons.Rounded.Tab
        "macwindow.badge.plus" -> Icons.Rounded.WebAsset
        "eyeglasses" -> Icons.Rounded.PrivacyTip
        "eye.slash" -> Icons.Rounded.VisibilityOff
        "xmark.circle" -> Icons.Rounded.Cancel
        else -> Icons.Rounded.ChevronRight
    }
}

@Composable
fun rememberAppIcon(app: AppInfo): ImageBitmap? {
    val iconHash = app.icon?.contentHashCode()
    return remember(app.bundleId, iconHash) {
        app.icon?.let { bytes -> BitmapFactory.decodeByteArray(bytes, 0, bytes.size)?.asImageBitmap() }
    }
}

/** Long-press menu for one app, built by the Mac: browser tabs, New Tab, New Window, Hide, Quit. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AppActionsSheet(app: AppInfo, onDismiss: () -> Unit) {
    val client = LocalRemoteClient.current
    val state = rememberClientState()
    val haptics = rememberHaptics()
    val menu = state.appActions?.takeIf { it.bundleId == app.bundleId }
    var timedOut by remember(app.bundleId) { mutableStateOf(false) }
    var confirming by remember { mutableStateOf<AppAction?>(null) }

    LaunchedEffect(app.bundleId) {
        client.requestAppActions(app.bundleId)
        delay(6_000)
        timedOut = true
    }
    DisposableEffect(app.bundleId) {
        onDispose { client.cancelAppActions() }
    }

    fun perform(action: AppAction) {
        haptics.light()
        if (menu == null) {
            // The Mac never answered: plain Open / Switch To, which every host understands.
            client.send(if (app.isRunning) RemoteCommand.ActivateApp(app.bundleId) else RemoteCommand.LaunchApp(app.bundleId))
        } else {
            client.send(RemoteCommand.AppAction(app.bundleId, action.id))
        }
        onDismiss()
    }

    fun tap(action: AppAction) {
        if (action.style == AppActionStyle.DESTRUCTIVE) confirming = action else perform(action)
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(),
        containerColor = MaterialTheme.colorScheme.surfaceContainer,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(start = 16.dp, end = 16.dp, bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(18.dp),
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
                modifier = Modifier.padding(horizontal = 4.dp),
            ) {
                val icon = rememberAppIcon(app)
                if (icon != null) {
                    Image(icon, contentDescription = null, filterQuality = FilterQuality.High, modifier = Modifier.size(32.dp))
                } else {
                    Icon(Icons.Rounded.Apps, contentDescription = null, modifier = Modifier.size(32.dp))
                }
                Text(app.name, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.SemiBold,
                    maxLines = 1, overflow = TextOverflow.Ellipsis)
            }

            when {
                menu != null -> {
                    if (menu.sections.isEmpty()) Message("There’s nothing to do with ${app.name} right now.")
                    menu.sections.forEach { section -> ActionSection(section, ::tap) }
                    menu.hint?.let { HintCard(icon = Icons.Rounded.PanTool, text = it) }
                }
                timedOut -> {
                    Message("The Mac didn’t answer.")
                    ActionSection(
                        AppActionSection("", listOf(AppAction("open", if (app.isRunning) "Switch To" else "Open", systemImage = "arrow.up.forward.app"))),
                        ::tap,
                    )
                }
                else -> Box(Modifier.fillMaxWidth().heightIn(min = 160.dp), contentAlignment = Alignment.Center) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        CircularProgressIndicator()
                        Text("Asking the Mac…", style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
            }
        }
    }

    confirming?.let { action ->
        AlertDialog(
            onDismissRequest = { confirming = null },
            icon = { Icon(Icons.Rounded.Cancel, contentDescription = null) },
            title = { Text("${action.title}?") },
            text = { Text("If something isn’t saved, the app asks on the Mac first.") },
            confirmButton = {
                TextButton(onClick = {
                    confirming = null
                    haptics.confirm()
                    perform(action)
                }) {
                    Text(action.title, color = MaterialTheme.colorScheme.error, fontWeight = FontWeight.SemiBold)
                }
            },
            dismissButton = { TextButton(onClick = { confirming = null }) { Text("Cancel") } },
            containerColor = MaterialTheme.colorScheme.surfaceContainerHigh,
        )
    }
}

@Composable
private fun Message(text: String) {
    Text(text, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(horizontal = 4.dp))
}

@Composable
private fun ActionSection(section: AppActionSection, onTap: (AppAction) -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (section.title.isNotEmpty()) {
            Text(section.title, style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.SemiBold,
                color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(horizontal = 6.dp))
        }
        Column(Modifier.fillMaxWidth().glass(RoundedCornerShape(22.dp))) {
            section.actions.forEachIndexed { index, action ->
                if (index > 0) HorizontalDivider(Modifier.padding(start = 52.dp), color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.5f))
                ActionRow(action) { onTap(action) }
            }
        }
    }
}

@Composable
private fun ActionRow(action: AppAction, onClick: () -> Unit) {
    val destructive = action.style == AppActionStyle.DESTRUCTIVE
    val color = if (destructive) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurface
    val active = action.isActive == true
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(role = Role.Button, onClick = onClick)
            .semantics { if (active) stateDescription = "Current tab" }
            .padding(horizontal = 14.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Icon(AppActionIcons.icon(action.systemImage), contentDescription = null, tint = color, modifier = Modifier.size(24.dp))
        Column(Modifier.weight(1f)) {
            Text(action.title, color = color, style = MaterialTheme.typography.bodyLarge, maxLines = 1, overflow = TextOverflow.Ellipsis)
            action.subtitle?.let {
                Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        if (active) {
            Icon(Icons.Rounded.Check, contentDescription = null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(20.dp))
        } else {
            Box(Modifier.width(20.dp))
        }
    }
}
