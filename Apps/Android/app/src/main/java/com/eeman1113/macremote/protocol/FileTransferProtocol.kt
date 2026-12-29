package com.eeman1113.macremote.protocol

import java.util.UUID

// Send to Mac. Mirror of MacRemoteKit `FileTransferProtocol.swift`.
//
// Phone to Mac: `fileOffer`, then (after `accepted`) `fileChunk`s in order, then `fileEnd`; or `fileCancel`.
// Mac to phone: `fileEvent` (accepted, progress, saved, failed, rejected). Every `progress` event acknowledges
// the chunks the Mac has written so far; the phone keeps at most [FileTransferLimits.MAX_UNACKNOWLEDGED_CHUNKS]
// in flight per file. Never send any of these to a host that doesn't list `HostFeature.FILES`: older hosts
// close the session on unknown messages.

object FileTransferLimits {
    const val CHUNK_SIZE = 256 * 1024
    const val MAX_FILE_SIZE = 500L * 1024 * 1024
    const val MAX_BATCH_COUNT = 100
    const val MAX_UNACKNOWLEDGED_CHUNKS = 4
    /** Files the phone sends at the same time (the Mac accepts up to 4). */
    const val MAX_CONCURRENT_SENDS = 2
}

data class FileOffer(
    val id: UUID,
    val name: String,
    val size: Long,
    val mimeType: String? = null,
    val batchId: UUID? = null,
    val batchIndex: Int? = null,
    val batchCount: Int? = null,
)

class FileChunk(val id: UUID, val index: Int, val data: ByteArray) {
    override fun equals(other: Any?): Boolean =
        other is FileChunk && other.id == id && other.index == index && other.data.contentEquals(data)
    override fun hashCode(): Int = (id.hashCode() * 31 + index) * 31 + data.contentHashCode()
    override fun toString(): String = "FileChunk($id, $index, ${data.size} bytes)"
}

class FileEnd(val id: UUID, val sha256: ByteArray) {
    override fun equals(other: Any?): Boolean = other is FileEnd && other.id == id && other.sha256.contentEquals(sha256)
    override fun hashCode(): Int = id.hashCode() * 31 + sha256.contentHashCode()
}

enum class FileEventState(val wire: String) {
    ACCEPTED("accepted"),
    PROGRESS("progress"),
    SAVED("saved"),
    FAILED("failed"),
    REJECTED("rejected"),
    ;

    companion object {
        fun fromWire(value: String): FileEventState? = entries.firstOrNull { it.wire == value }
    }
}

data class FileEvent(
    val id: UUID,
    val state: FileEventState,
    val bytesReceived: Long = 0,
    val chunksReceived: Int = 0,
    val savedName: String? = null,
    val message: String? = null,
)
