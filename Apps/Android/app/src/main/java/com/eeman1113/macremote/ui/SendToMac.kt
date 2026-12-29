package com.eeman1113.macremote.ui

import android.os.Build
import android.provider.MediaStore
import android.text.format.Formatter
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.AudioFile
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Description
import androidx.compose.material.icons.rounded.ErrorOutline
import androidx.compose.material.icons.rounded.FolderOpen
import androidx.compose.material.icons.rounded.Image
import androidx.compose.material.icons.rounded.Info
import androidx.compose.material.icons.rounded.Movie
import androidx.compose.material.icons.rounded.PhotoLibrary
import androidx.compose.material.icons.rounded.Upload
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.eeman1113.macremote.client.FileTransfersState
import com.eeman1113.macremote.client.LocalRemoteClient
import com.eeman1113.macremote.client.Phase
import com.eeman1113.macremote.client.TransferBatch
import com.eeman1113.macremote.client.TransferItem
import com.eeman1113.macremote.client.TransferStatus
import com.eeman1113.macremote.protocol.FileTransferLimits

/** Collects the Send to Mac transfer state. */
@Composable
fun rememberFileTransfers(): FileTransfersState {
    val client = LocalRemoteClient.current
    val state by client.files.state.collectAsState()
    return state
}

/** Most items the system photo picker allows at once (100 on most phones). */
private fun photoPickerLimit(): Int {
    val system = runCatching {
        if (Build.VERSION.SDK_INT >= 33) MediaStore.getPickImagesMaxLimit() else FileTransferLimits.MAX_BATCH_COUNT
    }.getOrDefault(FileTransferLimits.MAX_BATCH_COUNT)
    return system.coerceIn(2, FileTransferLimits.MAX_BATCH_COUNT)
}

/** Controls tab: pick photos, videos or any files and send them to the Mac. */
@Composable
fun SendToMacCard() {
    val client = LocalRemoteClient.current
    val state = rememberClientState()
    // Older hosts never get file messages; until the first state arrives we don't know yet.
    val unsupported = state.hostState != null && !state.supportsFiles
    val photos = rememberLauncherForActivityResult(ActivityResultContracts.PickMultipleVisualMedia(photoPickerLimit())) { uris ->
        if (uris.isNotEmpty()) client.sendFiles(uris)
    }
    val documents = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris ->
        if (uris.isNotEmpty()) client.sendFiles(uris)
    }

    GlassCard("Send to Mac", Icons.Rounded.Upload) {
        if (unsupported) {
            HintCard(Icons.Rounded.Info, "Update MacRemote Host on your Mac to receive files.")
        }
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            SendTile("Photos & Videos", Icons.Rounded.PhotoLibrary, enabled = !unsupported, modifier = Modifier.weight(1f)) {
                photos.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageAndVideo))
            }
            SendTile("Files", Icons.Rounded.FolderOpen, enabled = !unsupported, modifier = Modifier.weight(1f)) {
                documents.launch(arrayOf("*/*"))
            }
        }
        if (!unsupported) {
            Text(
                "Saved on the Mac in Downloads › MacDrop. Up to 100 at a time, 500 MB each.",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
}

@Composable
private fun SendTile(title: String, icon: ImageVector, enabled: Boolean, modifier: Modifier, onClick: () -> Unit) {
    GlassTile(
        onClick = onClick,
        modifier = modifier
            .fillMaxWidth()
            .heightIn(min = 76.dp),
        shape = RoundedCornerShape(20.dp),
        enabled = enabled,
        contentDescription = "Send $title to Mac",
    ) {
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(8.dp),
            modifier = Modifier.padding(horizontal = 6.dp, vertical = 12.dp),
        ) {
            Icon(icon, contentDescription = null, modifier = Modifier.size(26.dp))
            Text(title, style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.Medium, maxLines = 1)
        }
    }
}

/** A small floating capsule while files are sending and the sheet is closed. */
@Composable
fun TransferPill(transfers: FileTransfersState, onClick: () -> Unit, modifier: Modifier = Modifier) {
    val batch = transfers.batches.lastOrNull { it.isActive } ?: return
    Row(
        modifier = modifier
            .glass(RoundedCornerShape(percent = 50), MaterialTheme.colorScheme.surface.copy(alpha = 0.55f))
            .clickable(role = Role.Button, onClickLabel = "Show transfers", onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 9.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        CircularProgressIndicator(progress = { batch.progress }, modifier = Modifier.size(16.dp), strokeWidth = 2.dp,
            color = RemoteColors.IndigoLight)
        Text(
            if (batch.total == 1) "Sending to Mac" else "Sending ${minOf(batch.saved + 1, batch.total)} of ${batch.total}",
            style = MaterialTheme.typography.labelLarge,
            fontWeight = FontWeight.SemiBold,
        )
    }
}

/** Contents of the transfer sheet: what's sending, what's done, and why something failed. */
@Composable
fun TransferSheet(onDone: () -> Unit) {
    val client = LocalRemoteClient.current
    val state = rememberClientState()
    val transfers = rememberFileTransfers()
    val openMacs = LocalOpenMacs.current
    val macName = state.connectedHostName ?: "your Mac"

    val status: String? = when {
        !transfers.isActive -> null
        !state.hasTrustedMac -> "Pair with your Mac to send these files."
        state.supportsFiles -> "Sending to $macName"
        state.isConnected -> "Connecting to $macName…"
        state.phase is Phase.Connecting || state.phase is Phase.Pairing -> "Connecting to your Mac…"
        else -> "Waiting for your Mac. Make sure MacRemote Host is running on it."
    }
    val needsMac = transfers.isActive && !state.isConnected && state.phase !is Phase.Connecting && state.phase !is Phase.Pairing

    LazyColumn(
        modifier = Modifier
            .fillMaxWidth()
            .navigationBarsPadding(),
        contentPadding = PaddingValues(start = 20.dp, end = 20.dp, bottom = 20.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        item {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Icon(Icons.Rounded.Upload, contentDescription = null, tint = MaterialTheme.colorScheme.primary)
                Text("Send to Mac", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
            }
        }
        if (status != null) {
            item {
                Text(status, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
        transfers.message?.let { message ->
            item { HintCard(Icons.Rounded.Info, message) }
        }
        if (needsMac) {
            item {
                OutlinedButton(onClick = openMacs) { Text("Choose a Mac") }
            }
        }
        for (batch in transfers.batches.asReversed()) {
            item(key = "header-${batch.id}") { BatchHeader(batch) }
            items(batch.items, key = { it.id }) { item ->
                TransferRow(item, onCancel = { client.files.cancel(item.id) })
            }
        }
        item {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(top = 8.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp, Alignment.End),
            ) {
                if (transfers.isActive) {
                    OutlinedButton(onClick = { client.files.cancelAll() }) { Text("Cancel All") }
                } else if (transfers.batches.isNotEmpty()) {
                    OutlinedButton(onClick = { client.files.clearFinished() }) { Text("Clear") }
                }
                Button(
                    onClick = {
                        client.files.dismissMessage()
                        onDone()
                    },
                    colors = ButtonDefaults.buttonColors(containerColor = RemoteColors.Indigo, contentColor = Color.White),
                ) { Text(if (transfers.isActive) "Hide" else "Done") }
            }
        }
    }
}

@Composable
private fun BatchHeader(batch: TransferBatch) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(top = 8.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        val summary = buildString {
            append(if (batch.isActive) "${batch.saved} of ${batch.total} sent" else "${batch.saved} of ${batch.total} saved on the Mac")
            if (batch.failed > 0) append(", ${batch.failed} failed")
        }
        Text(summary, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
        LinearProgressIndicator(
            progress = { batch.progress },
            modifier = Modifier.fillMaxWidth(),
            color = if (batch.isActive || batch.failed == 0) RemoteColors.IndigoLight else RemoteColors.Orange,
        )
        batch.note?.let {
            Text(it, style = MaterialTheme.typography.bodySmall, color = RemoteColors.Orange)
        }
    }
}

@Composable
private fun TransferRow(item: TransferItem, onCancel: () -> Unit) {
    val context = LocalContext.current
    val size = Formatter.formatShortFileSize(context, item.size)
    val detail = when (item.status) {
        TransferStatus.QUEUED -> "$size, waiting"
        TransferStatus.OFFERED -> "$size, starting"
        TransferStatus.SENDING -> "${Formatter.formatShortFileSize(context, item.ackedBytes)} of $size"
        TransferStatus.SAVED -> if (item.savedName != null && item.savedName != item.name) "Saved as ${item.savedName}" else "$size, saved"
        TransferStatus.FAILED -> item.message ?: "Couldn’t send"
        TransferStatus.CANCELLED -> "Cancelled"
    }
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .glass(RoundedCornerShape(18.dp))
            .padding(horizontal = 14.dp, vertical = 10.dp)
            .semantics(mergeDescendants = true) { contentDescription = "${item.name}, $detail" },
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Icon(iconFor(item.mimeType), contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(item.name, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Medium,
                maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
            Text(
                detail,
                style = MaterialTheme.typography.bodySmall,
                color = if (item.status == TransferStatus.FAILED) RemoteColors.Red else MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            if (item.status == TransferStatus.SENDING) {
                LinearProgressIndicator(progress = { item.progress }, modifier = Modifier.fillMaxWidth(), color = RemoteColors.IndigoLight)
            }
        }
        Box(Modifier.size(40.dp), contentAlignment = Alignment.Center) {
            when (item.status) {
                TransferStatus.SAVED -> Icon(Icons.Rounded.CheckCircle, contentDescription = "Saved", tint = RemoteColors.Green)
                TransferStatus.FAILED -> Icon(Icons.Rounded.ErrorOutline, contentDescription = "Failed", tint = RemoteColors.Red)
                TransferStatus.CANCELLED -> Spacer(Modifier.size(24.dp))
                else -> IconButton(onClick = onCancel) { Icon(Icons.Rounded.Close, contentDescription = "Cancel ${item.name}") }
            }
        }
    }
}

private fun iconFor(mime: String?): ImageVector {
    val type = mime?.lowercase().orEmpty()
    return when {
        type.startsWith("image/") -> Icons.Rounded.Image
        type.startsWith("video/") -> Icons.Rounded.Movie
        type.startsWith("audio/") -> Icons.Rounded.AudioFile
        else -> Icons.Rounded.Description
    }
}
