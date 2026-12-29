import Foundation

// Send to Mac: files and photos from the phone, saved into ~/Downloads/MacDrop on the Mac.
//
// All messages are ordinary JSON `WireMessage`s inside the encrypted session:
//   phone → Mac: `fileOffer`, then (after `accepted`) `fileChunk`s in order, then `fileEnd`; or `fileCancel`.
//   Mac → phone: `fileEvent` (accepted, progress, saved, failed, rejected).
// A host advertises support with `HostFeature.files`; phones must not send any file message to a host that
// doesn't list it, because older hosts close the session on unknown messages.
//
// Flow control: every `progress` event acknowledges the chunks the Mac has written to disk so far. The phone
// keeps at most `FileTransferLimits.maxUnacknowledgedChunks` chunks in flight per file, so pings, commands and
// Window traffic keep flowing during a transfer.

extension HostFeature {
    public static let files = "files"
}

public enum FileTransferLimits {
    /// Raw bytes per `fileChunk` (about 350 KB of base64 in the frame, well under `ProtocolInfo.maxFrameSize`).
    public static let chunkSize = 256 * 1024
    /// Largest single file the Mac accepts.
    public static let maxFileSize: Int64 = 500 * 1024 * 1024
    /// Most files in one batch.
    public static let maxBatchCount = 100
    /// Chunks the phone may send ahead of the Mac's acknowledgements, per file.
    public static let maxUnacknowledgedChunks = 4
    /// Files the Mac receives at the same time from one phone.
    public static let maxConcurrentTransfers = 4
    /// Longest file name (in characters) the Mac accepts in an offer, before sanitizing.
    public static let maxOfferedNameLength = 1_024
}

/// Phone → Mac: "I want to send this file." The name is only a suggestion; the Mac sanitizes it.
public struct FileOffer: Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    /// Exact size in bytes.
    public var size: Int64
    public var mimeType: String?
    /// Files picked or shared together carry the same batch ID, their position and the batch size.
    public var batchID: UUID?
    public var batchIndex: Int?
    public var batchCount: Int?

    public init(id: UUID = UUID(), name: String, size: Int64, mimeType: String? = nil,
                batchID: UUID? = nil, batchIndex: Int? = nil, batchCount: Int? = nil) {
        self.id = id
        self.name = name
        self.size = size
        self.mimeType = mimeType
        self.batchID = batchID
        self.batchIndex = batchIndex
        self.batchCount = batchCount
    }
}

/// Phone → Mac: one piece of the file. `index` starts at 0 and increases by one.
public struct FileChunk: Codable, Equatable, Sendable {
    public var id: UUID
    public var index: Int
    public var data: Data

    public init(id: UUID, index: Int, data: Data) {
        self.id = id
        self.index = index
        self.data = data
    }
}

/// Phone → Mac: every chunk was sent. `sha256` is the digest of the whole file.
public struct FileEnd: Codable, Equatable, Sendable {
    public var id: UUID
    public var sha256: Data

    public init(id: UUID, sha256: Data) {
        self.id = id
        self.sha256 = sha256
    }
}

/// Phone → Mac: stop this transfer. The Mac deletes what it received.
public struct FileCancel: Codable, Equatable, Sendable {
    public var id: UUID

    public init(id: UUID) {
        self.id = id
    }
}

public enum FileEventState: String, Codable, Sendable {
    /// The Mac will take the file; start sending chunks.
    case accepted
    /// `chunksReceived` chunks (`bytesReceived` bytes) are on the Mac's disk. Doubles as the acknowledgement.
    case progress
    /// The file is complete, verified and saved as `savedName`.
    case saved
    /// The transfer stopped; `message` says why. The Mac deleted what it received.
    case failed
    /// The Mac refused the offer; `message` says why. Nothing was written.
    case rejected
}

/// Mac → phone: what happened to a transfer.
public struct FileEvent: Codable, Equatable, Sendable {
    public var id: UUID
    public var state: FileEventState
    public var bytesReceived: Int64
    public var chunksReceived: Int
    public var savedName: String?
    public var message: String?

    public init(id: UUID, state: FileEventState, bytesReceived: Int64 = 0, chunksReceived: Int = 0,
                savedName: String? = nil, message: String? = nil) {
        self.id = id
        self.state = state
        self.bytesReceived = bytesReceived
        self.chunksReceived = chunksReceived
        self.savedName = savedName
        self.message = message
    }
}
