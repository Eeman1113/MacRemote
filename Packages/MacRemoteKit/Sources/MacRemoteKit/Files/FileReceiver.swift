import CryptoKit
import Foundation

/// A file, or a batch folder, that finished arriving from a phone.
public struct ReceivedItem: Equatable, Sendable, Identifiable {
    public var id = UUID()
    /// The saved file, or the batch folder.
    public var url: URL
    public var isFolder: Bool
    /// Saved file names, in the order they finished.
    public var names: [String]
    public var mimeTypes: [String?]
    public var peerName: String
    public var receivedAt: Date

    public init(url: URL, isFolder: Bool, names: [String], mimeTypes: [String?], peerName: String, receivedAt: Date) {
        self.url = url
        self.isFolder = isFolder
        self.names = names
        self.mimeTypes = mimeTypes
        self.peerName = peerName
        self.receivedAt = receivedAt
    }

    /// "photo.jpg", "12 photos", "3 videos", "5 photos and videos" or "5 files".
    public var subject: String {
        if !isFolder, let name = names.first { return name }
        let count = names.count
        let images = mimeTypes.filter { $0?.lowercased().hasPrefix("image/") == true }.count
        let videos = mimeTypes.filter { $0?.lowercased().hasPrefix("video/") == true }.count
        let noun = switch true {
        case images == count: count == 1 ? "photo" : "photos"
        case videos == count: count == 1 ? "video" : "videos"
        case images + videos == count: "photos and videos"
        default: count == 1 ? "file" : "files"
        }
        return "\(count) \(noun)"
    }

    /// "Received photo.jpg from Pixel 9".
    public var title: String { "Received \(subject) from \(peerName)" }
}

/// Receives files from one phone session: validates every message, writes to a temporary file off the main
/// thread, verifies size and SHA-256, then moves the file into `root` (or a batch folder inside it) under a
/// sanitized, unique name. Partial files are deleted on cancel, failure and disconnect (`cancelAll`).
@MainActor
public final class FileReceiver {
    public let peerName: String
    /// ~/Downloads/MacDrop on the Mac.
    public let root: URL
    /// Checked for every offer (the "Receive files from phones" setting).
    public var isEnabled: () -> Bool = { true }
    public var disabledMessage = "This Mac isn’t accepting files. Turn on Receive Files in MacRemote Host › Settings."
    /// A single file, or a whole batch, was saved.
    public var onReceived: (ReceivedItem) -> Void = { _ in }
    /// A batch is considered finished after this long without any of its files arriving.
    public var batchIdleTimeout: Duration = .seconds(60)
    public var now: () -> Date = { Date() }

    private let send: (WireMessage) -> Void
    private let io = DispatchQueue(label: "MacRemoteKit.FileReceiver", qos: .utility)
    private var transfers: [UUID: Transfer] = [:]
    private var batches: [UUID: Batch] = [:]
    /// Chunks queued for disk per file before the phone is considered to ignore flow control.
    private static let maxPendingWrites = 16

    public init(peerName: String, root: URL, send: @escaping (WireMessage) -> Void) {
        self.peerName = peerName
        self.root = root
        self.send = send
    }

    public var activeTransferCount: Int { transfers.count }

    /// Handles a file message. Returns false for any other message.
    @discardableResult
    public func handle(_ message: WireMessage) -> Bool {
        switch message {
        case .fileOffer(let offer): receive(offer)
        case .fileChunk(let chunk): receive(chunk)
        case .fileEnd(let end): receive(end)
        case .fileCancel(let cancel): receive(cancel)
        default: return false
        }
        return true
    }

    /// The session ended: delete every partial file and report batches that saved something.
    public func cancelAll() {
        for transfer in transfers.values {
            let sink = transfer.sink
            io.async { sink.discard() }
        }
        transfers.removeAll()
        for batch in Array(batches.values) { complete(batch) }
    }

    // MARK: Messages

    private func receive(_ offer: FileOffer) {
        guard transfers[offer.id] == nil else { return reject(offer, "This file is already being sent.", batch: nil) }

        var batch: Batch?
        if let count = offer.batchCount, count > 1 {
            guard count <= FileTransferLimits.maxBatchCount else {
                return reject(offer, "You can send up to \(FileTransferLimits.maxBatchCount) files at a time.", batch: nil)
            }
            guard let batchID = offer.batchID, let index = offer.batchIndex, (0..<count).contains(index) else {
                return reject(offer, "The phone sent an invalid batch.", batch: nil)
            }
            let existing = batches[batchID]
            guard existing == nil || existing!.count == count, existing?.finished.contains(index) != true else {
                return reject(offer, "The phone sent an invalid batch.", batch: nil)
            }
            batch = existing ?? {
                let created = Batch(id: batchID, count: count,
                                    folder: BatchFolder(name: FileNames.batchFolderName(peerName: peerName, date: now())))
                batches[batchID] = created
                return created
            }()
            batch?.idleTask?.cancel()
        }

        guard isEnabled() else { return reject(offer, disabledMessage, batch: batch) }
        guard offer.size >= 0 else { return reject(offer, "The phone sent an invalid file size.", batch: batch) }
        guard offer.size <= FileTransferLimits.maxFileSize else {
            return reject(offer, "\(FileNames.sanitize(offer.name)) is larger than 500 MB.", batch: batch)
        }
        guard offer.name.count <= FileTransferLimits.maxOfferedNameLength else {
            return reject(offer, "The file name is too long.", batch: batch)
        }
        guard transfers.count < FileTransferLimits.maxConcurrentTransfers else {
            return reject(offer, "The Mac is busy receiving other files. Try again in a moment.", batch: batch)
        }

        let transfer = Transfer(offer: offer, sink: FileSink(root: root), batch: batch)
        transfers[offer.id] = transfer
        let sink = transfer.sink
        io.async {
            let error = sink.open()
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.opened(transfer, error: error) }
            }
        }
    }

    private func opened(_ transfer: Transfer, error: String?) {
        guard transfers[transfer.offer.id] === transfer else { return }
        if let error { return fail(transfer, "Couldn’t save on the Mac: \(error)") }
        transfer.accepted = true
        send(.fileEvent(FileEvent(id: transfer.offer.id, state: .accepted)))
        // An empty file has no chunks; the phone sends fileEnd right away.
    }

    private func receive(_ chunk: FileChunk) {
        guard let transfer = transfers[chunk.id] else { return } // Already cancelled or failed.
        guard transfer.accepted, !transfer.ending else { return fail(transfer, "The phone sent data too early.") }
        guard chunk.index == transfer.nextIndex else { return fail(transfer, "The file arrived out of order.") }
        guard !chunk.data.isEmpty, chunk.data.count <= FileTransferLimits.chunkSize else {
            return fail(transfer, "The phone sent an invalid piece of the file.")
        }
        guard transfer.received + Int64(chunk.data.count) <= transfer.offer.size else {
            return fail(transfer, "More data arrived than the phone offered.")
        }
        guard transfer.pendingWrites < Self.maxPendingWrites else { return fail(transfer, "The phone sent data too fast.") }

        transfer.nextIndex += 1
        transfer.received += Int64(chunk.data.count)
        transfer.pendingWrites += 1
        let sink = transfer.sink
        let data = chunk.data
        io.async {
            let error = sink.write(data)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.wrote(transfer, bytes: data.count, error: error) }
            }
        }
    }

    private func wrote(_ transfer: Transfer, bytes: Int, error: String?) {
        guard transfers[transfer.offer.id] === transfer else { return }
        if let error { return fail(transfer, "Couldn’t write the file on the Mac: \(error)") }
        transfer.pendingWrites -= 1
        transfer.written += Int64(bytes)
        transfer.chunksWritten += 1
        send(.fileEvent(FileEvent(id: transfer.offer.id, state: .progress, bytesReceived: transfer.written,
                                  chunksReceived: transfer.chunksWritten)))
    }

    private func receive(_ end: FileEnd) {
        guard let transfer = transfers[end.id] else { return }
        guard transfer.accepted, !transfer.ending else { return fail(transfer, "The phone finished the file too early.") }
        guard transfer.received == transfer.offer.size else { return fail(transfer, "The file arrived incomplete.") }
        transfer.ending = true

        let sink = transfer.sink
        let name = FileNames.sanitize(transfer.offer.name)
        let size = transfer.offer.size
        let expected = end.sha256
        let root = root
        let folder = transfer.batch?.folder
        io.async {
            let outcome: SaveOutcome
            if let error = sink.finish(expectedSize: size, expectedDigest: expected) {
                sink.discard()
                outcome = .failed(error)
            } else {
                do {
                    let directory = try folder?.ensure(in: root) ?? root
                    outcome = .saved(try sink.move(into: directory, name: name))
                } catch {
                    sink.discard()
                    outcome = .failed("Couldn’t save on the Mac: \(error.localizedDescription)")
                }
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.finished(transfer, outcome) }
            }
        }
    }

    private func finished(_ transfer: Transfer, _ outcome: SaveOutcome) {
        guard transfers[transfer.offer.id] === transfer else { return }
        switch outcome {
        case .failed(let message):
            fail(transfer, message)
        case .saved(let url):
            transfers.removeValue(forKey: transfer.offer.id)
            send(.fileEvent(FileEvent(id: transfer.offer.id, state: .saved, bytesReceived: transfer.written,
                                      chunksReceived: transfer.chunksWritten, savedName: url.lastPathComponent)))
            if let batch = transfer.batch {
                batch.saved.append((url, transfer.offer.mimeType))
                finish(index: transfer.offer.batchIndex ?? 0, in: batch)
            } else {
                onReceived(ReceivedItem(url: url, isFolder: false, names: [url.lastPathComponent],
                                        mimeTypes: [transfer.offer.mimeType], peerName: peerName, receivedAt: now()))
            }
        }
    }

    private func receive(_ cancel: FileCancel) {
        guard let transfer = transfers.removeValue(forKey: cancel.id) else { return }
        let sink = transfer.sink
        io.async { sink.discard() }
        if let batch = transfer.batch { finish(index: transfer.offer.batchIndex ?? 0, in: batch) }
    }

    // MARK: Outcomes

    private func reject(_ offer: FileOffer, _ message: String, batch: Batch?) {
        send(.fileEvent(FileEvent(id: offer.id, state: .rejected, message: message)))
        if let batch, let index = offer.batchIndex { finish(index: index, in: batch) }
    }

    private func fail(_ transfer: Transfer, _ message: String) {
        transfers.removeValue(forKey: transfer.offer.id)
        let sink = transfer.sink
        io.async { sink.discard() }
        send(.fileEvent(FileEvent(id: transfer.offer.id, state: .failed, bytesReceived: transfer.written,
                                  chunksReceived: transfer.chunksWritten, message: message)))
        if let batch = transfer.batch { finish(index: transfer.offer.batchIndex ?? 0, in: batch) }
    }

    private func finish(index: Int, in batch: Batch) {
        batch.finished.insert(index)
        if batch.finished.count >= batch.count {
            complete(batch)
            return
        }
        // The phone may stop before sending every file (cancelled, app closed): report what arrived.
        batch.idleTask?.cancel()
        let timeout = batchIdleTimeout
        batch.idleTask = Task { [weak self, weak batch] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled, let self, let batch else { return }
            if self.transfers.values.contains(where: { $0.batch === batch }) { return self.finish(index: index, in: batch) }
            self.complete(batch)
        }
    }

    private func complete(_ batch: Batch) {
        batch.idleTask?.cancel()
        guard batches[batch.id] === batch else { return }
        batches.removeValue(forKey: batch.id)
        guard let first = batch.saved.first else { return }
        onReceived(ReceivedItem(url: first.url.deletingLastPathComponent(), isFolder: true,
                                names: batch.saved.map(\.url.lastPathComponent), mimeTypes: batch.saved.map(\.mimeType),
                                peerName: peerName, receivedAt: now()))
    }

    // MARK: State

    @MainActor private final class Transfer {
        let offer: FileOffer
        let sink: FileSink
        let batch: Batch?
        var accepted = false
        var ending = false
        var nextIndex = 0
        var received: Int64 = 0
        var written: Int64 = 0
        var chunksWritten = 0
        var pendingWrites = 0

        init(offer: FileOffer, sink: FileSink, batch: Batch?) {
            self.offer = offer
            self.sink = sink
            self.batch = batch
        }
    }

    @MainActor private final class Batch {
        let id: UUID
        let count: Int
        let folder: BatchFolder
        var finished: Set<Int> = []
        var saved: [(url: URL, mimeType: String?)] = []
        var idleTask: Task<Void, Never>?

        init(id: UUID, count: Int, folder: BatchFolder) {
            self.id = id
            self.count = count
            self.folder = folder
        }
    }

    private enum SaveOutcome: Sendable {
        case saved(URL)
        case failed(String)
    }
}

/// A batch's folder inside MacDrop, created on first use. Only touched on the receiver's I/O queue.
final class BatchFolder: @unchecked Sendable {
    let name: String
    private var url: URL?

    init(name: String) {
        self.name = name
    }

    func ensure(in root: URL) throws -> URL {
        if let url { return url }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for attempt in 1...999 {
            let candidate = root.appendingPathComponent(FileNames.candidate(name, attempt: attempt), isDirectory: true)
            // mkdir fails if the name exists, so two batches can never share a folder.
            if mkdir(candidate.path, 0o755) == 0 {
                url = candidate
                return candidate
            }
            guard errno == EEXIST else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        }
        throw CocoaError(.fileWriteFileExists)
    }
}

/// One incoming file: a temporary file on the same volume as MacDrop plus a running SHA-256.
/// Only touched on the receiver's I/O queue.
final class FileSink: @unchecked Sendable {
    private let root: URL
    private var temporaryDirectory: URL?
    private var temporaryFile: URL?
    private var handle: FileHandle?
    private var hasher = SHA256()
    private var size: Int64 = 0

    init(root: URL) {
        self.root = root
    }

    /// Returns an error message, or nil on success.
    func open() -> String? {
        do {
            let manager = FileManager.default
            try manager.createDirectory(at: root, withIntermediateDirectories: true)
            // A private temporary folder on the same volume, so the final move is an atomic rename.
            let directory = try manager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: root, create: true)
            temporaryDirectory = directory
            let file = directory.appendingPathComponent("incoming")
            guard manager.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                throw CocoaError(.fileWriteUnknown)
            }
            temporaryFile = file
            handle = try FileHandle(forWritingTo: file)
            return nil
        } catch {
            discard()
            return error.localizedDescription
        }
    }

    func write(_ data: Data) -> String? {
        guard let handle else { return "The file isn’t open." }
        do {
            try handle.write(contentsOf: data)
            hasher.update(data: data)
            size += Int64(data.count)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Closes the file and checks it. Returns an error message, or nil when size and digest match.
    func finish(expectedSize: Int64, expectedDigest: Data) -> String? {
        if temporaryFile == nil { return "The file isn’t open." }
        do {
            try handle?.synchronize()
            try handle?.close()
            handle = nil
        } catch {
            return error.localizedDescription
        }
        guard size == expectedSize else { return "The file arrived incomplete." }
        guard Data(hasher.finalize()) == expectedDigest else { return "The file was damaged on the way. Try sending it again." }
        return nil
    }

    /// Moves the verified file into `directory` as `name`, or "name (2)", "name (3)"… if taken. Never overwrites.
    func move(into directory: URL, name: String) throws -> URL {
        guard let source = temporaryFile else { throw CocoaError(.fileNoSuchFile) }
        for attempt in 1...999 {
            let destination = directory.appendingPathComponent(FileNames.candidate(name, attempt: attempt), isDirectory: false)
            // Atomic, and fails instead of replacing an existing file.
            if renamex_np(source.path, destination.path, UInt32(RENAME_EXCL)) == 0 {
                temporaryFile = nil
                cleanUp()
                markQuarantined(destination)
                return destination
            }
            switch errno {
            case EEXIST: continue
            case EXDEV:
                // Not on the same volume after all: copy (which also refuses to overwrite).
                if FileManager.default.fileExists(atPath: destination.path) { continue }
                try FileManager.default.copyItem(at: source, to: destination)
                discard()
                markQuarantined(destination)
                return destination
            default:
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        }
        throw CocoaError(.fileWriteFileExists)
    }

    /// Deletes everything this sink wrote that wasn't moved into place.
    func discard() {
        try? handle?.close()
        handle = nil
        if let temporaryFile { try? FileManager.default.removeItem(at: temporaryFile) }
        temporaryFile = nil
        cleanUp()
    }

    private func cleanUp() {
        if let temporaryDirectory { try? FileManager.default.removeItem(at: temporaryDirectory) }
        temporaryDirectory = nil
    }

    /// Received files get the same quarantine flag as downloads, so Gatekeeper checks any app or script.
    private func markQuarantined(_ url: URL) {
        #if os(macOS)
        let properties: [String: Any] = ["LSQuarantineAgentName": "MacRemote Host", "LSQuarantineType": "LSQuarantineTypeOtherDownload"]
        try? (url as NSURL).setResourceValue(properties, forKey: .quarantinePropertiesKey)
        #endif
    }
}
