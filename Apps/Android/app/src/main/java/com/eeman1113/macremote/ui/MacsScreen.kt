package com.eeman1113.macremote.ui

import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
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
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.DirectionsRun
import androidx.compose.material.icons.rounded.DirectionsWalk
import androidx.compose.material.icons.rounded.LaptopMac
import androidx.compose.material.icons.rounded.MoreVert
import androidx.compose.material.icons.rounded.Shield
import androidx.compose.material.icons.rounded.Warning
import androidx.compose.material.icons.rounded.WifiOff
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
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
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.eeman1113.macremote.client.Availability
import com.eeman1113.macremote.client.HostEntry
import com.eeman1113.macremote.client.LocalRemoteClient
import com.eeman1113.macremote.client.Phase
import com.eeman1113.macremote.diagnostics.AppLog
import android.widget.Toast
import androidx.compose.material.icons.rounded.BugReport
import androidx.compose.material.icons.rounded.ContentCopy
import androidx.compose.material.icons.rounded.Share
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.foundation.clickable
import kotlinx.coroutines.delay
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.LinkOff
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.OutlinedTextField
import androidx.compose.ui.text.input.KeyboardType
import com.eeman1113.macremote.client.ManualAddress
import com.eeman1113.macremote.protocol.ProtocolInfo

/** Device picker and settings. */
@Composable
fun MacsScreen(contentPadding: PaddingValues) {
    val client = LocalRemoteClient.current
    val state = rememberClientState()
    val mine = state.hosts.filter { it.isTrusted }
    val nearby = state.hosts.filter { !it.isTrusted }
    var addingByAddress by remember { mutableStateOf(false) }

    if (addingByAddress) {
        AddByAddressDialog(
            onAdd = { host, port ->
                addingByAddress = false
                client.addManualMac(host, port)
            },
            onDismiss = { addingByAddress = false },
        )
    }

    LazyColumn(
        modifier = Modifier.fillMaxSize(),
        contentPadding = PaddingValues(
            top = contentPadding.calculateTopPadding() + 8.dp,
            bottom = contentPadding.calculateBottomPadding() + 24.dp,
            start = 16.dp,
            end = 16.dp,
        ),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        item(key = "title") {
            Text(
                "Macs",
                style = MaterialTheme.typography.displaySmall,
                fontWeight = FontWeight.Bold,
                modifier = Modifier.padding(start = 4.dp, top = 8.dp, bottom = 8.dp),
            )
        }

        state.browserError?.let { error ->
            item(key = "browserError") {
                SectionCard {
                    Row(
                        modifier = Modifier.padding(16.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        Icon(Icons.Rounded.WifiOff, contentDescription = null, tint = RemoteColors.Orange)
                        Text(error, style = MaterialTheme.typography.bodyMedium, color = RemoteColors.Orange)
                    }
                }
            }
        }

        (state.phase as? Phase.Failed)?.let { failed ->
            item(key = "failure") {
                SectionCard {
                    Row(
                        modifier = Modifier.padding(16.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        Icon(Icons.Rounded.Warning, contentDescription = null, tint = RemoteColors.Orange)
                        Text(failed.message, style = MaterialTheme.typography.bodyMedium)
                    }
                    RowDivider()
                    val context = LocalContext.current
                    Row(Modifier.padding(horizontal = 6.dp)) {
                        TextButton(onClick = { client.dismissFailure() }) { Text("Dismiss") }
                        TextButton(onClick = { AppLog.share(context) }) { Text("Share Log") }
                    }
                }
            }
        }

        item(key = "mine") {
            Section(header = "My Macs") {
                if (mine.isEmpty()) {
                    Text(
                        "Macs you pair with appear here and reconnect automatically.",
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.padding(16.dp),
                    )
                }
                mine.forEachIndexed { index, host ->
                    if (index > 0) RowDivider(inset = 74.dp)
                    HostRow(
                        host,
                        onForget = { client.forget(host.id) },
                        onRemoveAddress = if (host.hasManualAddress) ({ client.removeManualMac(host.id) }) else null,
                    )
                }
            }
        }

        item(key = "nearby") {
            Section(
                header = "Nearby",
                footer = "New Macs need a one-time pairing: you’ll confirm the same 6-digit code on both screens.",
            ) {
                if (nearby.isEmpty()) {
                    Row(
                        modifier = Modifier.padding(16.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        CircularProgressIndicator(
                            modifier = Modifier.size(20.dp),
                            strokeWidth = 2.dp,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                        Text(
                            "Looking for Macs running MacRemote Host…",
                            style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                }
                nearby.forEachIndexed { index, host ->
                    if (index > 0) RowDivider(inset = 74.dp)
                    HostRow(
                        host,
                        onForget = null,
                        onRemoveAddress = if (host.hasManualAddress) ({ client.removeManualMac(host.id) }) else null,
                    )
                }
                RowDivider(inset = if (nearby.isEmpty()) 16.dp else 52.dp)
                ActionRow(Icons.Rounded.Add, "Add Mac by Address") { addingByAddress = true }
            }
        }

        item(key = "settings") {
            SettingsSections(deviceName = state.deviceName, onDeviceName = client::setDeviceName)
        }
    }
}

@Composable
private fun Section(
    header: String,
    footer: String? = null,
    content: @Composable ColumnScope.() -> Unit,
) {
    Column(Modifier.padding(top = 12.dp)) {
        Text(
            header.uppercase(),
            style = MaterialTheme.typography.labelMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.padding(start = 16.dp, bottom = 8.dp),
        )
        SectionCard(content = content)
        if (footer != null) {
            Text(
                footer,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 8.dp),
            )
        }
    }
}

@Composable
private fun SectionCard(content: @Composable ColumnScope.() -> Unit) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .glass(RoundedCornerShape(24.dp))
            .animateContentSize(),
        content = content,
    )
}

@Composable
private fun RowDivider(inset: androidx.compose.ui.unit.Dp = 16.dp) {
    HorizontalDivider(
        modifier = Modifier.padding(start = inset),
        thickness = 0.5.dp,
        color = MaterialTheme.colorScheme.outlineVariant,
    )
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun HostRow(host: HostEntry, onForget: (() -> Unit)?, onRemoveAddress: (() -> Unit)? = null) {
    val client = LocalRemoteClient.current
    val haptics = rememberHaptics()
    var menuOpen by remember { mutableStateOf(false) }
    val enabled = host.availability != Availability.OFFLINE

    val status = when (host.availability) {
        Availability.CONNECTED -> "Connected"
        Availability.CONNECTING -> "Connecting…"
        Availability.AVAILABLE -> when {
            !host.isTrusted && host.viaAddress != null -> "${host.viaAddress} — tap to pair"
            !host.isTrusted -> "New — tap to pair"
            host.viaAddress != null -> "Via ${host.viaAddress}"
            else -> "Available"
        }
        Availability.OFFLINE -> "Not nearby"
    }

    val hasMenu = onForget != null || onRemoveAddress != null
    Box {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .combinedClickable(
                    enabled = enabled || hasMenu,
                    onLongClick = if (!hasMenu) null else {
                        {
                            haptics.heavy()
                            menuOpen = true
                        }
                    },
                    onClick = {
                        if (!enabled) return@combinedClickable
                        haptics.light()
                        when (host.availability) {
                            Availability.CONNECTED, Availability.CONNECTING -> client.disconnect()
                            Availability.AVAILABLE, Availability.OFFLINE -> client.connect(host.id)
                        }
                    },
                )
                .padding(horizontal = 16.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(44.dp)
                    .glass(CircleShape),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    Icons.Rounded.LaptopMac,
                    contentDescription = null,
                    tint = if (host.availability == Availability.CONNECTED) RemoteColors.Green else MaterialTheme.colorScheme.onSurface,
                )
            }
            Column(
                Modifier
                    .weight(1f)
                    .graphicsLayer { alpha = if (enabled) 1f else 0.5f },
            ) {
                Text(
                    host.name,
                    style = MaterialTheme.typography.bodyLarge,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(status, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            when (host.availability) {
                Availability.CONNECTED -> Text("Disconnect", style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.primary)
                Availability.CONNECTING -> CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
                Availability.AVAILABLE -> Text(
                    if (host.isTrusted) "Connect" else "Pair",
                    style = MaterialTheme.typography.bodyMedium,
                    fontWeight = FontWeight.SemiBold,
                    modifier = Modifier
                        .glass(RoundedCornerShape(percent = 50), RemoteColors.Indigo.copy(alpha = 0.3f))
                        .padding(horizontal = 14.dp, vertical = 6.dp),
                )
                Availability.OFFLINE -> Unit
            }
            if (hasMenu) {
                IconButton(onClick = { menuOpen = true }, modifier = Modifier.size(32.dp)) {
                    Icon(Icons.Rounded.MoreVert, contentDescription = "More options for ${host.name}", tint = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        }
        if (hasMenu) {
            DropdownMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
                if (onRemoveAddress != null) {
                    DropdownMenuItem(
                        text = { Text(if (host.isTrusted) "Remove Address" else "Remove") },
                        leadingIcon = { Icon(Icons.Rounded.LinkOff, contentDescription = null) },
                        onClick = {
                            menuOpen = false
                            haptics.light()
                            onRemoveAddress()
                        },
                    )
                }
                if (onForget != null) DropdownMenuItem(
                    text = { Text("Forget This Mac", color = MaterialTheme.colorScheme.error) },
                    leadingIcon = { Icon(Icons.Rounded.Delete, contentDescription = null, tint = MaterialTheme.colorScheme.error) },
                    onClick = {
                        menuOpen = false
                        haptics.reject()
                        onForget()
                    },
                )
            }
        }
    }
}

@Composable
private fun SettingsSections(deviceName: String, onDeviceName: (String) -> Unit) {
    val settings = LocalRemoteSettings.current
    val haptics = rememberHaptics()
    val focusManager = LocalFocusManager.current

    var name by remember { mutableStateOf(deviceName) }
    var focused by remember { mutableStateOf(false) }

    // Follow external changes while the field isn't being edited.
    LaunchedEffect(deviceName) { if (!focused) name = deviceName }
    // Save shortly after typing stops.
    LaunchedEffect(name) {
        delay(700)
        val trimmed = name.trim()
        if (trimmed.isNotEmpty() && trimmed != deviceName) onDeviceName(trimmed)
    }

    fun commit() {
        val trimmed = name.trim()
        if (trimmed.isEmpty()) {
            name = deviceName
        } else if (trimmed != deviceName) {
            onDeviceName(trimmed)
        }
    }

    Column {
        Section(header = "This Phone") {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 52.dp)
                    .padding(horizontal = 16.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text("Name", style = MaterialTheme.typography.bodyLarge)
                Spacer(Modifier.width(16.dp))
                BasicTextField(
                    value = name,
                    onValueChange = { name = it.take(64) },
                    singleLine = true,
                    textStyle = MaterialTheme.typography.bodyLarge.copy(
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        textAlign = TextAlign.End,
                    ),
                    cursorBrush = SolidColor(MaterialTheme.colorScheme.primary),
                    keyboardOptions = KeyboardOptions(
                        capitalization = KeyboardCapitalization.Words,
                        imeAction = ImeAction.Done,
                    ),
                    keyboardActions = KeyboardActions(onDone = {
                        commit()
                        focusManager.clearFocus()
                    }),
                    modifier = Modifier
                        .weight(1f)
                        .onFocusChanged { state ->
                            if (focused && !state.isFocused) commit()
                            focused = state.isFocused
                        },
                )
            }
        }

        Section(header = "Trackpad") {
            Column(Modifier.padding(start = 16.dp, end = 16.dp, top = 14.dp, bottom = 6.dp)) {
                Text("Pointer Speed", style = MaterialTheme.typography.bodyLarge)
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Icon(Icons.Rounded.DirectionsWalk, contentDescription = "Slower", tint = MaterialTheme.colorScheme.onSurfaceVariant)
                    Slider(
                        value = settings.pointerSpeed,
                        onValueChange = { settings.pointerSpeed = it },
                        valueRange = RemoteSettings.POINTER_SPEED_RANGE,
                        modifier = Modifier.weight(1f),
                        colors = SliderDefaults.colors(
                            thumbColor = MaterialTheme.colorScheme.primary,
                            activeTrackColor = MaterialTheme.colorScheme.primary,
                            inactiveTrackColor = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.18f),
                        ),
                    )
                    Icon(Icons.Rounded.DirectionsRun, contentDescription = "Faster", tint = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
            RowDivider()
            SwitchRow("Natural Scrolling", settings.naturalScrolling) {
                haptics.selection()
                settings.naturalScrolling = it
            }
            RowDivider()
            SwitchRow("Haptics", settings.haptics) {
                settings.haptics = it
                haptics.selection() // fires only when turning on
            }
        }

        HelpSection()

        Row(
            modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 20.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Icon(Icons.Rounded.Shield, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(18.dp))
            Text(
                "Control traffic goes directly between your devices and is end-to-end encrypted.",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
}

@Composable
private fun SwitchRow(title: String, checked: Boolean, onChange: (Boolean) -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 56.dp)
            .padding(horizontal = 16.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(title, style = MaterialTheme.typography.bodyLarge, modifier = Modifier.weight(1f))
        Switch(
            checked = checked,
            onCheckedChange = onChange,
            colors = SwitchDefaults.colors(
                checkedTrackColor = RemoteColors.Green,
                checkedThumbColor = Color.White,
                checkedBorderColor = Color.Transparent,
            ),
        )
    }
}

/** Lets testers send their diagnostic log to the developer. */
@Composable
private fun HelpSection() {
    val context = LocalContext.current
    Section(
        header = "Help",
        footer = "The log shows connection events and errors, with no keys and nothing you typed. Send it to the developer when something doesn’t work.",
    ) {
        ActionRow(Icons.Rounded.Share, "Share Log") { AppLog.share(context) }
        RowDivider(inset = 52.dp)
        ActionRow(Icons.Rounded.ContentCopy, "Copy Log") {
            AppLog.copyToClipboard(context)
            Toast.makeText(context, "Log copied", Toast.LENGTH_SHORT).show()
        }
        RowDivider(inset = 52.dp)
        ActionRow(Icons.Rounded.BugReport, "Clear Log") {
            AppLog.clear()
            Toast.makeText(context, "Log cleared", Toast.LENGTH_SHORT).show()
        }
    }
}

@Composable
private fun ActionRow(icon: ImageVector, title: String, onClick: () -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 52.dp)
            .clickable(onClick = onClick)
            .padding(horizontal = 16.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        Icon(icon, contentDescription = null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(20.dp))
        Text(title, style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.primary)
    }
}

/** "Add Mac by Address": for Tailscale or any routed network where NSD doesn't find the Mac. */
@Composable
private fun AddByAddressDialog(onAdd: (host: String, port: Int) -> Unit, onDismiss: () -> Unit) {
    var address by remember { mutableStateOf("") }
    var port by remember { mutableStateOf(ProtocolInfo.DEFAULT_PORT.toString()) }
    var error by remember { mutableStateOf<String?>(null) }

    /** A pasted "host:port" moves its port into the port field. */
    fun splitPort() {
        val (host, embedded) = ManualAddress.split(address)
        if (embedded != null && embedded.isNotBlank() && embedded.all { it.isDigit() }) {
            address = host
            port = embedded
        }
    }

    fun submit() {
        splitPort()
        when (val result = ManualAddress.parse(address, port)) {
            is ManualAddress.Result.Ok -> onAdd(result.host, result.port)
            is ManualAddress.Result.Error -> error = result.message
        }
    }

    AlertDialog(
        onDismissRequest = onDismiss,
        icon = { Icon(Icons.Rounded.LaptopMac, contentDescription = null) },
        title = { Text("Add Mac by Address") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                OutlinedTextField(
                    value = address,
                    onValueChange = {
                        address = it.take(255)
                        error = null
                    },
                    label = { Text("Address") },
                    placeholder = { Text("100.101.102.103 or my-mac.tailnet.ts.net") },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(
                        keyboardType = KeyboardType.Uri,
                        capitalization = KeyboardCapitalization.None,
                        autoCorrectEnabled = false,
                        imeAction = ImeAction.Next,
                    ),
                    modifier = Modifier
                        .fillMaxWidth()
                        .onFocusChanged { if (!it.isFocused) splitPort() },
                )
                OutlinedTextField(
                    value = port,
                    onValueChange = { value ->
                        port = value.filter { it.isDigit() }.take(5)
                        error = null
                    },
                    label = { Text("Port") },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number, imeAction = ImeAction.Done),
                    keyboardActions = KeyboardActions(onDone = { submit() }),
                    modifier = Modifier.fillMaxWidth(),
                )
                error?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error) }
                Text(
                    "Use this for Tailscale or another network where your Mac doesn’t appear automatically. " +
                        "Find the address in the MacRemote menu on your Mac.",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        },
        confirmButton = {
            TextButton(onClick = { submit() }) { Text("Add", fontWeight = FontWeight.SemiBold) }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text("Cancel") }
        },
        containerColor = MaterialTheme.colorScheme.surfaceContainerHigh,
    )
}
