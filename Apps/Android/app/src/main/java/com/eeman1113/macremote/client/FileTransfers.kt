package com.eeman1113.macremote.client

import android.content.ContentResolver
import android.content.Context
import android.content.res.AssetFileDescriptor
import android.net.Uri
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import com.eeman1113.macremote.diagnostics.AppLog
import com.eeman1113.macremote.protocol.FileChunk
import com.eeman1113.macremote.protocol.FileEnd
import com.eeman1113.macremote.protocol.FileEvent
import com.eeman1113.macremote.protocol.FileEventState
import com.eeman1113.macremote.protocol.FileOffer
import com.eeman1113.macremote.protocol.FileTransferLimits
import com.eeman1113.macremote.protocol.WireMessage
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import java.io.IOException
import java.io.InputStream
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.Executor
import kotlin.math.min

/** Something to send: a shared or picked file. [open] is called on a background thread. */
interface FileSource {
    val name: String
    val size: Long
    val mimeType: String?
    fun open(): InputStream
}

/** A content:// file, read by streaming through the ContentResolver (never loaded into memory). */
class UriFileSource(
    private val resolver: ContentResolver,
    val uri: Uri,
    override val name: String,
    override val size: Long,
    override val mimeType: String?,
) : FileSource {
    override fun open(): InputStream = resolver.openInputStream(uri) ?: throw IOException("Couldn’t open $name")

    companion object {
        /** Reads the display name, size and type. Call off the main thread. Returns null if unreadable. */
        fun resolve(context: Context, uri: Uri): UriFileSource? {
            val resolver = context.contentResolver
            var name: String? = null
            var size: Long? = null
            runCatching {
                resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        val nameIndex = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                        val sizeIndex = cursor.getColumnIndex(OpenableColumns.SIZE)
                        if (nameIndex >= 0 && !cursor.isNull(nameIndex)) name = cursor.getString(nameIndex)
                        if (sizeIndex >= 0 && !cursor.isNull(sizeIndex)) size = cursor.getLong(sizeIndex)
                    }
                }
            }.onFailure { AppLog.w(TAG, "Couldn’t query a shared file", it) }
            val mime = runCatching { resolver.getType(uri) }.getOrNull()
                ?: name?.substringAfterLast('.', "")?.lowercase()?.let { MimeTypeMap.getSingleton().getMimeTypeFromExtension(it) }
            if (size == null || size!! < 0) size = measure(resolver, uri)
            val exactSize = size ?: return null
            var displayName = name?.takeIf { it.isNotBlank() } ?: uri.lastPathSegment?.substringAfterLast('/')?.takeIf { it.isNotBlank() } ?: "File"
            // Keep a real extension so the Mac opens it with the right app.
            if (!displayName.contains('.') && mime != null) {
                MimeTypeMap.getSingleton().getExtensionFromMimeType(mime)?.let { displayName += ".$it" }
            }
            return UriFileSource(resolver, uri, displayName, exactSize, mime)
        }

        private fun measure(resolver: ContentResolver, uri: Uri): Long? {
            runCatching {
                resolver.openAssetFileDescriptor(uri, "r")?.use { if (it.length != AssetFileDescriptor.UNKNOWN_LENGTH) return it.length }
            }
            // Last resort: count the bytes (streams, never buffers the file).
            return runCatching {
                resolver.openInputStream(uri)?.use { input ->
                    val buffer = ByteArray(64 * 1024)
                    var total = 0L
                    while (true) {
                        val read = input.read(buffer)
                        if (read < 0) break
                        total += read
                    }
                    total
                }
            }.getOrNull()
        }

        private const val TAG = "FileTransfers"
    }
}

enum class TransferStatus { QUEUED, OFFERED, SENDING, SAVED, FAILED, CANCELLED }

data class TransferItem(
    /** Stable for the UI; each attempt uses a new transfer ID on the wire. */
    val id: UUID,
    val name: String,
    val size: Long,
    val mimeType: String?,
    val status: TransferStatus = TransferStatus.QUEUED,
    /** Bytes the Mac has written to disk. */
    val ackedBytes: Long = 0,
    val savedName: String? = null,
    val message: String? = null,
) {
    val isFinished: Boolean get() = status == TransferStatus.SAVED || status == TransferStatus.FAILED || status == TransferStatus.CANCELLED
    val progress: Float get() = when {
        status == TransferStatus.SAVED -> 1f
        size <= 0 -> 0f
        else -> (ackedBytes.toFloat() / size).coerceIn(0f, 1f)
    }
}

data class TransferBatch(val id: UUID, val items: List<TransferItem>, val note: String? = null) {
    val total: Int get() = items.size
    val saved: Int get() = items.count { it.status == TransferStatus.SAVED }
    val failed: Int get() = items.count { it.status == TransferStatus.FAILED }
    val isActive: Boolean get() = items.any { !it.isFinished }
    /** Overall progress by bytes (finished files count in full). */
    val progress: Float get() {
        val totalBytes = items.sumOf { it.size.coerceAtLeast(1) }
        val done = items.sumOf { if (it.isFinished) it.size.coerceAtLeast(1) else it.ackedBytes }
        return if (totalBytes == 0L) 0f else (done.toFloat() / totalBytes).coerceIn(0f, 1f)
    }
}

data class FileTransfersState(
    val batches: List<TransferBatch> = emptyList(),
    /** A message to show instead of sending (e.g. the Mac's host is too old). */
    val message: String? = null,
    /** Increments whenever the transfer sheet should open (new files, or a message). */
    val presentRequest: Int = 0,
) {
    val isActive: Boolean get() = batches.any { it.isActive }
    val sendingCount: Int get() = batches.sumOf { b -> b.items.count { !it.isFinished } }
}

/**
 * Sends files to the connected Mac, at most [FileTransferLimits.MAX_CONCURRENT_SENDS] at a time and at most
 * [FileTransferLimits.MAX_UNACKNOWLEDGED_CHUNKS] unacknowledged chunks per file, so the session stays responsive.
 * Files are read and hashed on [io]; every public method must be called on [main].
 */
class FileTransferManager(private val main: Executor, private val io: Executor) {
    /** Sends a message to a Mac that supports files; callable from any thread. False if there's none. */
    var send: (WireMessage) -> Boolean = { false }
    /** Called on [main] when the last file finished. */
    var onIdle: () -> Unit = {}

    private val _state = MutableStateFlow(FileTransfersState())
    val state: StateFlow<FileTransfersState> = _state.asStateFlow()

    private var ready = false
    private val sources = HashMap<UUID, FileSource>()
    /** By transfer ID (the ID on the wire). */
    private val active = LinkedHashMap<UUID, Active>()
    private val attempts = HashMap<UUID, Int>()

    private class Active(val itemId: UUID, val transferId: UUID, val source: FileSource) {
        // Main thread.
        var accepted = false
        var reading = false
        var ended = false
        var sentChunks = 0
        var sentBytes = 0L
        var ackedChunks = 0
        // I/O thread.
        var stream: InputStream? = null
        val digest: MessageDigest = MessageDigest.getInstance("SHA-256")
        @Volatile var stopped = false
    }

    val isBusy: Boolean get() = _state.value.isActive

    /** Queues one batch. Files over 500 MB fail right away. */
    fun enqueue(files: List<FileSource>, note: String? = null) {
        if (files.isEmpty()) {
            showMessage(note ?: "Couldn’t read the shared files.")
            return
        }
        val items = files.map { source ->
            val id = UUID.randomUUID()
            sources[id] = source
            if (source.size > FileTransferLimits.MAX_FILE_SIZE) {
                TransferItem(id, source.name, source.size, source.mimeType, TransferStatus.FAILED, message = "Larger than 500 MB.")
            } else {
                TransferItem(id, source.name, source.size, source.mimeType)
            }
        }
        val batch = TransferBatch(UUID.randomUUID(), items, note)
        AppLog.i(TAG, "Queued ${items.size} file(s), ${items.sumOf { it.size }} bytes")
        _state.update { it.copy(batches = it.batches + batch, message = null, presentRequest = it.presentRequest + 1) }
        checkIdle()
        pump()
    }

    fun showMessage(message: String) {
        _state.update { it.copy(message = message, presentRequest = it.presentRequest + 1) }
    }

    fun dismissMessage() {
        _state.update { it.copy(message = null) }
    }

    /** The connected Mac does (or doesn't) accept files. Queued files fail if it doesn't. */
    fun hostSupport(supportsFiles: Boolean, unsupportedMessage: String) {
        if (supportsFiles) {
            if (!ready) AppLog.i(TAG, "Mac accepts files")
            ready = true
            pump()
        } else {
            ready = false
            if (isBusy) {
                AppLog.i(TAG, "The Mac's host doesn't accept files; not sending")
                finishAllUnfinished(TransferStatus.FAILED, unsupportedMessage)
                showMessage(unsupportedMessage)
            }
        }
    }

    /** The session ended: files in flight start over on the next connection (the Mac deleted the partial file). */
    fun connectionLost() {
        ready = false
        if (active.isEmpty()) return
        AppLog.i(TAG, "Connection lost with ${active.size} file(s) in flight")
        for (transfer in active.values.toList()) {
            stop(transfer)
            val tries = (attempts[transfer.itemId] ?: 0) + 1
            attempts[transfer.itemId] = tries
            if (tries >= MAX_ATTEMPTS) {
                updateItem(transfer.itemId) { it.copy(status = TransferStatus.FAILED, message = "Lost the connection to the Mac.") }
            } else {
                updateItem(transfer.itemId) { it.copy(status = TransferStatus.QUEUED, ackedBytes = 0) }
            }
        }
        active.clear()
        checkIdle()
    }

    fun handle(event: FileEvent) {
        val transfer = active[event.id] ?: return
        when (event.state) {
            FileEventState.ACCEPTED -> {
                transfer.accepted = true
                transfer.reading = true
                updateItem(transfer.itemId) { it.copy(status = TransferStatus.SENDING) }
                io.execute {
                    if (transfer.stopped) return@execute
                    val error = try {
                        transfer.stream = transfer.source.open()
                        null
                    } catch (e: Exception) {
                        AppLog.w(TAG, "Couldn’t open a file", e)
                        "Couldn’t read this file."
                    }
                    main.execute {
                        transfer.reading = false
                        if (error != null) fail(transfer, error) else fill(transfer)
                    }
                }
            }
            FileEventState.PROGRESS -> {
                transfer.ackedChunks = maxOf(transfer.ackedChunks, event.chunksReceived)
                updateItem(transfer.itemId) { it.copy(ackedBytes = event.bytesReceived) }
                fill(transfer)
            }
            FileEventState.SAVED -> {
                AppLog.i(TAG, "Saved on the Mac (${transfer.source.size} bytes)")
                finish(transfer) { it.copy(status = TransferStatus.SAVED, ackedBytes = it.size, savedName = event.savedName) }
            }
            FileEventState.FAILED, FileEventState.REJECTED -> {
                AppLog.i(TAG, "Mac ${event.state.wire} a file: ${event.message}")
                fail(transfer, event.message ?: "The Mac couldn’t save this file.")
            }
        }
    }

    fun cancel(itemId: UUID) {
        val transfer = active.values.firstOrNull { it.itemId == itemId }
        if (transfer != null) {
            send(WireMessage.FileCancelMessage(transfer.transferId))
            finish(transfer) { it.copy(status = TransferStatus.CANCELLED) }
        } else {
            updateItem(itemId) { if (it.isFinished) it else it.copy(status = TransferStatus.CANCELLED) }
            checkIdle()
        }
    }

    fun cancelAll() {
        for (transfer in active.values.toList()) send(WireMessage.FileCancelMessage(transfer.transferId))
        for (transfer in active.values) stop(transfer)
        active.clear()
        finishAllUnfinished(TransferStatus.CANCELLED, null)
    }

    /** Removes batches that are done. */
    fun clearFinished() {
        _state.update { state ->
            val (done, keep) = state.batches.partition { !it.isActive }
            for (batch in done) for (item in batch.items) { sources.remove(item.id); attempts.remove(item.id) }
            state.copy(batches = keep, message = null)
        }
    }

    // MARK: Sending

    private fun pump() {
        if (!ready) return
        while (active.size < FileTransferLimits.MAX_CONCURRENT_SENDS) {
            val next = nextQueued() ?: break
            if (!start(next.first, next.second)) break
        }
    }

    private fun nextQueued(): Pair<TransferBatch, Int>? {
        for (batch in _state.value.batches) {
            val index = batch.items.indexOfFirst { it.status == TransferStatus.QUEUED }
            if (index >= 0) return batch to index
        }
        return null
    }

    private fun start(batch: TransferBatch, index: Int): Boolean {
        val item = batch.items[index]
        val source = sources[item.id] ?: run {
            updateItem(item.id) { it.copy(status = TransferStatus.FAILED, message = "Couldn’t read this file.") }
            return true
        }
        val transfer = Active(item.id, UUID.randomUUID(), source)
        val inBatch = batch.items.size > 1
        val offer = FileOffer(
            id = transfer.transferId, name = item.name, size = item.size, mimeType = item.mimeType,
            batchId = if (inBatch) batch.id else null,
            batchIndex = if (inBatch) index else null,
            batchCount = if (inBatch) batch.items.size else null,
        )
        if (!send(WireMessage.FileOfferMessage(offer))) {
            ready = false
            return false
        }
        active[transfer.transferId] = transfer
        updateItem(item.id) { it.copy(status = TransferStatus.OFFERED, ackedBytes = 0, message = null) }
        return true
    }

    /** Reads and sends the next chunk if the window allows. The last chunk is followed by fileEnd. */
    private fun fill(transfer: Active) {
        if (!transfer.accepted || transfer.reading || transfer.ended || transfer.stopped) return
        if (transfer.sentChunks - transfer.ackedChunks >= FileTransferLimits.MAX_UNACKNOWLEDGED_CHUNKS) return
        val size = transfer.source.size
        val want = min(FileTransferLimits.CHUNK_SIZE.toLong(), size - transfer.sentBytes).toInt()
        val isLast = transfer.sentBytes + want >= size
        val index = transfer.sentChunks
        transfer.reading = true
        io.execute {
            if (transfer.stopped) return@execute
            var error: String? = null
            var sent = true
            try {
                if (want > 0) {
                    val bytes = readFully(transfer.stream ?: throw IOException("not open"), want)
                    if (bytes.size < want) throw IOException("short read")
                    transfer.digest.update(bytes)
                    sent = send(WireMessage.FileChunkMessage(FileChunk(transfer.transferId, index, bytes)))
                }
                if (sent && isLast) {
                    sent = send(WireMessage.FileEndMessage(FileEnd(transfer.transferId, transfer.digest.digest())))
                    runCatching { transfer.stream?.close() }
                }
            } catch (e: IOException) {
                AppLog.w(TAG, "Reading a file failed", e)
                error = "Couldn’t read this file. It may have changed or been deleted."
            }
            main.execute {
                transfer.reading = false
                when {
                    error != null -> {
                        send(WireMessage.FileCancelMessage(transfer.transferId))
                        fail(transfer, error)
                    }
                    !sent -> Unit // The connection is gone; connectionLost() requeues it.
                    else -> {
                        if (want > 0) transfer.sentChunks++
                        transfer.sentBytes += want
                        if (isLast) transfer.ended = true
                        fill(transfer)
                    }
                }
            }
        }
    }

    private fun readFully(input: InputStream, count: Int): ByteArray {
        val buffer = ByteArray(count)
        var filled = 0
        while (filled < count) {
            val read = input.read(buffer, filled, count - filled)
            if (read < 0) break
            filled += read
        }
        return if (filled == count) buffer else buffer.copyOf(filled)
    }

    private fun fail(transfer: Active, message: String) {
        finish(transfer) { it.copy(status = TransferStatus.FAILED, message = message) }
    }

    private fun finish(transfer: Active, change: (TransferItem) -> TransferItem) {
        if (active.remove(transfer.transferId) == null) return
        stop(transfer)
        updateItem(transfer.itemId, change)
        pump()
        checkIdle()
    }

    private fun stop(transfer: Active) {
        transfer.stopped = true
        io.execute { runCatching { transfer.stream?.close() } }
    }

    private fun finishAllUnfinished(status: TransferStatus, message: String?) {
        _state.update { state ->
            state.copy(batches = state.batches.map { batch ->
                batch.copy(items = batch.items.map { if (it.isFinished) it else it.copy(status = status, message = message) })
            })
        }
        checkIdle()
    }

    private fun updateItem(id: UUID, change: (TransferItem) -> TransferItem) {
        _state.update { state ->
            state.copy(batches = state.batches.map { batch ->
                if (batch.items.none { it.id == id }) batch
                else batch.copy(items = batch.items.map { if (it.id == id) change(it) else it })
            })
        }
    }

    private var wasBusy = false

    private fun checkIdle() {
        val busy = isBusy
        if (wasBusy && !busy) {
            val batches = _state.value.batches
            AppLog.i(TAG, "Done: ${batches.sumOf { it.saved }} saved, ${batches.sumOf { it.failed }} failed")
            onIdle()
        }
        wasBusy = busy
    }

    private companion object {
        const val TAG = "FileTransfers"
        const val MAX_ATTEMPTS = 4
    }
}
