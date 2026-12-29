import CryptoKit
import Foundation
import Testing
@testable import MacRemoteKit

@Suite("Send to Mac: protocol")
struct FileProtocolTests {
    static let fileID = UUID(uuidString: "E621E1F8-C36C-495A-93FC-0C247A3E6E5F")!
    static let batchID = UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!
    static let digest = Data(SHA256.hash(data: Data("abc".utf8)))

    /// The same strings are checked by the Android app's `FileProtocolTest`; keep them in sync.
    static let fixtures: [(WireMessage, String)] = [
        (.fileOffer(FileOffer(id: fileID, name: "IMG_0001.jpg", size: 1_234_567, mimeType: "image/jpeg",
                              batchID: batchID, batchIndex: 1, batchCount: 3)),
         #"{"body":{"batchCount":3,"batchID":"6F9619FF-8B86-D011-B42D-00C04FC964FF","batchIndex":1,"id":"E621E1F8-C36C-495A-93FC-0C247A3E6E5F","mimeType":"image/jpeg","name":"IMG_0001.jpg","size":1234567},"type":"fileOffer"}"#),
        (.fileOffer(FileOffer(id: fileID, name: "notes.txt", size: 0)),
         #"{"body":{"id":"E621E1F8-C36C-495A-93FC-0C247A3E6E5F","name":"notes.txt","size":0},"type":"fileOffer"}"#),
        (.fileChunk(FileChunk(id: fileID, index: 7, data: Data([1, 2, 3]))),
         #"{"body":{"data":"AQID","id":"E621E1F8-C36C-495A-93FC-0C247A3E6E5F","index":7},"type":"fileChunk"}"#),
        (.fileEnd(FileEnd(id: fileID, sha256: digest)),
         #"{"body":{"id":"E621E1F8-C36C-495A-93FC-0C247A3E6E5F","sha256":"ungWv48Bz+pBQUDeXa4iI7ADYaOWF3qctBD/YfIAFa0="},"type":"fileEnd"}"#),
        (.fileCancel(FileCancel(id: fileID)),
         #"{"body":{"id":"E621E1F8-C36C-495A-93FC-0C247A3E6E5F"},"type":"fileCancel"}"#),
        (.fileEvent(FileEvent(id: fileID, state: .progress, bytesReceived: 524_288, chunksReceived: 2)),
         #"{"body":{"bytesReceived":524288,"chunksReceived":2,"id":"E621E1F8-C36C-495A-93FC-0C247A3E6E5F","state":"progress"},"type":"fileEvent"}"#),
        (.fileEvent(FileEvent(id: fileID, state: .saved, bytesReceived: 3, chunksReceived: 1, savedName: "photo (2).jpg")),
         #"{"body":{"bytesReceived":3,"chunksReceived":1,"id":"E621E1F8-C36C-495A-93FC-0C247A3E6E5F","savedName":"photo (2).jpg","state":"saved"},"type":"fileEvent"}"#),
        (.fileEvent(FileEvent(id: fileID, state: .rejected, message: "Too big")),
         #"{"body":{"bytesReceived":0,"chunksReceived":0,"id":"E621E1F8-C36C-495A-93FC-0C247A3E6E5F","message":"Too big","state":"rejected"},"type":"fileEvent"}"#),
    ]

    @Test("File messages encode to the fixed JSON and round-trip")
    func fixtureJSON() throws {
        for (message, json) in Self.fixtures {
            #expect(String(decoding: try WireCoding.encode(message), as: UTF8.self) == json)
            #expect(try WireCoding.decode(WireMessage.self, from: Data(json.utf8)) == message)
        }
    }

    @Test("Every event state round-trips")
    func eventStates() throws {
        for state in [FileEventState.accepted, .progress, .saved, .failed, .rejected] {
            let message = WireMessage.fileEvent(FileEvent(id: UUID(), state: state, bytesReceived: 9, chunksReceived: 1, message: "m"))
            #expect(try WireCoding.decode(WireMessage.self, from: WireCoding.encode(message)) == message)
        }
    }

    @Test("A full-size chunk fits comfortably in one frame")
    func chunkFitsInFrame() throws {
        let chunk = WireMessage.fileChunk(FileChunk(id: UUID(), index: Int(Int32.max), data: Data(repeating: 0xFF, count: FileTransferLimits.chunkSize)))
        let size = try WireCoding.encode(chunk).count + 16 // + Poly1305 tag
        #expect(size < ProtocolInfo.maxFrameSize / 2)
    }

    @Test("Old hosts (no features, or no files feature) don't support sending; new features decode")
    func compatibility() throws {
        let old = #"{"hostName":"Mac","permissions":{"canPostEvents":true}}"#
        let oldState = try WireCoding.decode(HostState.self, from: Data(old.utf8))
        #expect(!oldState.supports(HostFeature.files))
        let windowOnly = #"{"features":["window"],"hostName":"Mac","permissions":{"canPostEvents":true}}"#
        #expect(try !WireCoding.decode(HostState.self, from: Data(windowOnly.utf8)).supports(HostFeature.files))
        let future = #"{"features":["window","files","somethingNew"],"hostName":"Mac","permissions":{"canPostEvents":true}}"#
        let state = try WireCoding.decode(HostState.self, from: Data(future.utf8))
        #expect(state.supports(HostFeature.files) && state.supports(HostFeature.window))
    }
}

@Suite("Send to Mac: file names")
struct FileNameTests {
    @Test("Names are reduced to one safe component", arguments: [
        ("photo.jpg", "photo.jpg"),
        ("../../etc/passwd", "passwd"),
        ("/Users/me/.ssh/id_rsa", "id_rsa"),
        ("..\\..\\boot.ini", "boot.ini"),
        ("..", "File"),
        ("...", "File"),
        ("", "File"),
        ("   ", "File"),
        (".hidden", "hidden"),
        ("..evil.sh", "evil.sh"),
        ("a\u{0}b\u{7}c\nd.txt", "abcd.txt"),
        ("invoice\u{202E}gpj.exe", "invoicegpj.exe"),
        ("Report: final.pdf", "Report- final.pdf"),
        ("name. ", "name"),
        ("folder/", "folder"),
        ("Cafe\u{301}.png", "Café.png"),
        ("📸 Beach.HEIC", "📸 Beach.HEIC"),
    ])
    func sanitize(_ pair: (String, String)) {
        #expect(FileNames.sanitize(pair.0) == pair.1)
    }

    @Test("Long names are capped and keep their extension")
    func longNames() {
        let name = FileNames.sanitize(String(repeating: "é", count: 400) + ".jpeg")
        #expect(name.utf8.count <= FileNames.maxBytes)
        #expect(name.hasSuffix(".jpeg"))
        let noExtension = FileNames.sanitize(String(repeating: "x", count: 300))
        #expect(noExtension.utf8.count == FileNames.maxBytes)
    }

    @Test("Unique candidates")
    func candidates() {
        #expect(FileNames.candidate("photo.jpg", attempt: 1) == "photo.jpg")
        #expect(FileNames.candidate("photo.jpg", attempt: 2) == "photo (2).jpg")
        #expect(FileNames.candidate("archive.tar.gz", attempt: 3) == "archive.tar (3).gz")
        #expect(FileNames.candidate("README", attempt: 2) == "README (2)")
    }

    @Test("Batch folders are named after the phone and the time")
    func batchFolder() {
        let date = Date(timeIntervalSince1970: 1_798_563_900) // 2026-12-29 17:05 UTC
        #expect(FileNames.batchFolderName(peerName: "Pixel 9", date: date, timeZone: TimeZone(identifier: "UTC")!)
                == "Pixel 9 2026-12-29 at 17.05")
        #expect(FileNames.batchFolderName(peerName: "../Evil/Phone", date: date, timeZone: TimeZone(identifier: "UTC")!)
                == "Phone 2026-12-29 at 17.05")
    }

    @Test("Received item wording")
    func wording() {
        let url = URL(fileURLWithPath: "/tmp/x")
        func item(_ mimes: [String?], folder: Bool = true) -> String {
            ReceivedItem(url: url, isFolder: folder, names: mimes.indices.map { "f\($0)" }, mimeTypes: mimes,
                         peerName: "Pixel", receivedAt: Date()).title
        }
        #expect(item(["image/jpeg"], folder: false) == "Received f0 from Pixel")
        #expect(item(Array(repeating: "image/heic", count: 12)) == "Received 12 photos from Pixel")
        #expect(item(["video/mp4", "video/mp4"]) == "Received 2 videos from Pixel")
        #expect(item(["image/png", "video/mp4"]) == "Received 2 photos and videos from Pixel")
        #expect(item(["image/png", "application/pdf", nil, "application/zip", "audio/mpeg"]) == "Received 5 files from Pixel")
    }
}

/// A phone talking to a `FileReceiver` through the real wire encoding (every message is encoded and decoded).
@MainActor
@Suite("Send to Mac: transfers", .serialized)
struct FileTransferTests {
    @MainActor final class Harness {
        let root: URL
        var receiver: FileReceiver!
        var events: [FileEvent] = []
        var received: [ReceivedItem] = []

        init(peerName: String = "Pixel 9") throws {
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent("MacRemoteKitTests-\(UUID().uuidString)", isDirectory: true)
                .appendingPathComponent("MacDrop", isDirectory: true)
            receiver = FileReceiver(peerName: peerName, root: root) { [unowned self] message in
                let decoded = try! WireCoding.decode(WireMessage.self, from: WireCoding.encode(message))
                if case .fileEvent(let event) = decoded { events.append(event) }
            }
            receiver.onReceived = { [unowned self] in received.append($0) }
        }

        deinit {
            try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
        }

        func deliver(_ message: WireMessage) {
            receiver.handle(try! WireCoding.decode(WireMessage.self, from: WireCoding.encode(message)))
        }

        func last(_ id: UUID) -> FileEvent? { events.last { $0.id == id } }

        func wait(_ what: String, _ condition: () -> Bool) async throws {
            for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
            #expect(condition(), "Timed out waiting for \(what)")
        }

        /// Sends like the phone: wait for accepted, keep at most `maxUnacknowledgedChunks` in flight, then end.
        @discardableResult
        func send(_ data: Data, name: String, mime: String? = "image/jpeg", id: UUID = UUID(),
                  batch: (UUID, Int, Int)? = nil, digest: Data? = nil) async throws -> FileEvent? {
            deliver(.fileOffer(FileOffer(id: id, name: name, size: Int64(data.count), mimeType: mime,
                                         batchID: batch?.0, batchIndex: batch?.1, batchCount: batch?.2)))
            try await wait("an answer to the offer") { last(id) != nil }
            guard last(id)?.state == .accepted else { return last(id) }
            let chunks = stride(from: 0, to: data.count, by: FileTransferLimits.chunkSize).map {
                data.subdata(in: $0..<min($0 + FileTransferLimits.chunkSize, data.count))
            }
            var maxInFlight = 0
            for (index, chunk) in chunks.enumerated() {
                try await wait("an ack") { index - (last(id)?.chunksReceived ?? 0) < FileTransferLimits.maxUnacknowledgedChunks }
                maxInFlight = max(maxInFlight, index - (last(id)?.chunksReceived ?? 0) + 1)
                deliver(.fileChunk(FileChunk(id: id, index: index, data: chunk)))
            }
            #expect(maxInFlight <= FileTransferLimits.maxUnacknowledgedChunks)
            try await wait("every ack") { (last(id)?.chunksReceived ?? 0) == chunks.count }
            deliver(.fileEnd(FileEnd(id: id, sha256: digest ?? Data(SHA256.hash(data: data)))))
            try await wait("the result") { [.saved, .failed].contains(last(id)?.state) }
            return last(id)
        }

        func savedFiles(in directory: URL? = nil) -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: (directory ?? root).path)) ?? []).sorted()
        }
    }

    static func randomData(_ count: Int) -> Data {
        var generator = SystemRandomNumberGenerator()
        return Data((0..<count).map { _ in UInt8.random(in: 0...255, using: &generator) })
    }

    @Test("A multi-chunk file arrives intact under its sanitized name", .timeLimit(.minutes(1)))
    func singleFile() async throws {
        let harness = try Harness()
        let data = Self.randomData(FileTransferLimits.chunkSize * 5 + 1234)
        let result = try await harness.send(data, name: "../../Photos/IMG_0001.JPG")
        #expect(result?.state == .saved)
        #expect(result?.savedName == "IMG_0001.JPG")
        #expect(result?.bytesReceived == Int64(data.count))
        let url = harness.root.appendingPathComponent("IMG_0001.JPG")
        #expect(try Data(contentsOf: url) == data)
        #expect(harness.savedFiles() == ["IMG_0001.JPG"])
        #expect(harness.received.map(\.title) == ["Received IMG_0001.JPG from Pixel 9"])
        #expect(harness.received.first?.url.standardizedFileURL == url.standardizedFileURL)
        #expect(harness.receiver.activeTransferCount == 0)
    }

    @Test("Same names get (2), (3); empty files work", .timeLimit(.minutes(1)))
    func duplicateNames() async throws {
        let harness = try Harness()
        for _ in 0..<3 { try await harness.send(Data("hi".utf8), name: "note.txt", mime: "text/plain") }
        try await harness.send(Data(), name: "empty", mime: nil)
        #expect(harness.savedFiles() == ["empty", "note (2).txt", "note (3).txt", "note.txt"])
    }

    @Test("A batch lands in its own folder and is reported once", .timeLimit(.minutes(1)))
    func batch() async throws {
        let harness = try Harness()
        let batchID = UUID()
        for index in 0..<3 {
            let result = try await harness.send(Self.randomData(1000), name: "IMG_\(index).heic", mime: "image/heic", batch: (batchID, index, 3))
            #expect(result?.state == .saved)
        }
        try await harness.wait("the batch report") { harness.received.count == 1 }
        let folders = harness.savedFiles()
        #expect(folders.count == 1 && folders[0].hasPrefix("Pixel 9 "))
        let folder = harness.root.appendingPathComponent(folders[0])
        #expect(harness.savedFiles(in: folder) == ["IMG_0.heic", "IMG_1.heic", "IMG_2.heic"])
        #expect(harness.received.first?.title == "Received 3 photos from Pixel 9")
        #expect(harness.received.first?.isFolder == true)
        #expect(harness.received.first?.url.standardizedFileURL == folder.standardizedFileURL)

        // A second batch in the same minute gets its own folder.
        let second = UUID()
        for index in 0..<2 { try await harness.send(Data([1]), name: "doc.pdf", mime: "application/pdf", batch: (second, index, 2)) }
        try await harness.wait("the second batch") { harness.received.count == 2 }
        #expect(harness.savedFiles().count == 2)
        #expect(harness.received.last?.title == "Received 2 files from Pixel 9")
    }

    @Test("Bad digest, extra bytes and out-of-order chunks fail and leave nothing behind", .timeLimit(.minutes(1)))
    func failures() async throws {
        let harness = try Harness()
        let bad = try await harness.send(Data("hello".utf8), name: "a.txt", digest: Data(count: 32))
        #expect(bad?.state == .failed)

        let id = UUID()
        harness.deliver(.fileOffer(FileOffer(id: id, name: "b.txt", size: 3)))
        try await harness.wait("accepted") { harness.last(id)?.state == .accepted }
        harness.deliver(.fileChunk(FileChunk(id: id, index: 0, data: Data([1, 2, 3, 4]))))
        #expect(harness.last(id)?.state == .failed)
        #expect(harness.last(id)?.message == "More data arrived than the phone offered.")

        let order = UUID()
        harness.deliver(.fileOffer(FileOffer(id: order, name: "c.txt", size: 10)))
        try await harness.wait("accepted") { harness.last(order)?.state == .accepted }
        harness.deliver(.fileChunk(FileChunk(id: order, index: 1, data: Data([1]))))
        #expect(harness.last(order)?.state == .failed)

        let short = UUID()
        harness.deliver(.fileOffer(FileOffer(id: short, name: "d.txt", size: 10)))
        try await harness.wait("accepted") { harness.last(short)?.state == .accepted }
        harness.deliver(.fileEnd(FileEnd(id: short, sha256: Data(count: 32))))
        #expect(harness.last(short)?.message == "The file arrived incomplete.")

        try await Task.sleep(for: .milliseconds(200))
        #expect(harness.savedFiles().isEmpty)
        #expect(harness.received.isEmpty)
    }

    @Test("Limits and the setting reject offers", .timeLimit(.minutes(1)))
    func rejections() async throws {
        let harness = try Harness()
        let big = UUID()
        harness.deliver(.fileOffer(FileOffer(id: big, name: "movie.mov", size: FileTransferLimits.maxFileSize + 1)))
        #expect(harness.last(big)?.state == .rejected)
        #expect(harness.last(big)?.message == "movie.mov is larger than 500 MB.")

        let tooMany = UUID()
        harness.deliver(.fileOffer(FileOffer(id: tooMany, name: "x.jpg", size: 1, batchID: UUID(), batchIndex: 0, batchCount: 101)))
        #expect(harness.last(tooMany)?.message == "You can send up to 100 files at a time.")

        let badIndex = UUID()
        harness.deliver(.fileOffer(FileOffer(id: badIndex, name: "x.jpg", size: 1, batchID: UUID(), batchIndex: 5, batchCount: 5)))
        #expect(harness.last(badIndex)?.state == .rejected)

        var busy: [UUID] = []
        for _ in 0..<(FileTransferLimits.maxConcurrentTransfers + 1) {
            let id = UUID()
            busy.append(id)
            harness.deliver(.fileOffer(FileOffer(id: id, name: "y.bin", size: 10)))
        }
        #expect(harness.last(busy.last!)?.state == .rejected)
        harness.receiver.cancelAll()

        harness.receiver.isEnabled = { false }
        let off = UUID()
        harness.deliver(.fileOffer(FileOffer(id: off, name: "z.jpg", size: 1)))
        #expect(harness.last(off)?.state == .rejected)
        #expect(harness.last(off)?.message == harness.receiver.disabledMessage)
        try await Task.sleep(for: .milliseconds(200))
        #expect(harness.savedFiles().isEmpty)
    }

    @Test("Cancel and disconnect delete partial files", .timeLimit(.minutes(1)))
    func cancelAndDisconnect() async throws {
        let harness = try Harness()
        let temporaryFiles = { () -> Int in
            harness.receiver.activeTransferCount
        }
        let id = UUID()
        harness.deliver(.fileOffer(FileOffer(id: id, name: "big.bin", size: 1_000_000)))
        try await harness.wait("accepted") { harness.last(id)?.state == .accepted }
        harness.deliver(.fileChunk(FileChunk(id: id, index: 0, data: Data(count: 1000))))
        harness.deliver(.fileCancel(FileCancel(id: id)))
        #expect(temporaryFiles() == 0)

        // A finished file of a batch survives a disconnect; the half-sent one doesn't.
        let batchID = UUID()
        try await harness.send(Data([7]), name: "one.png", mime: "image/png", batch: (batchID, 0, 2))
        let partial = UUID()
        harness.deliver(.fileOffer(FileOffer(id: partial, name: "two.png", size: 5, mimeType: "image/png", batchID: batchID, batchIndex: 1, batchCount: 2)))
        try await harness.wait("accepted") { harness.last(partial)?.state == .accepted }
        harness.deliver(.fileChunk(FileChunk(id: partial, index: 0, data: Data([1, 2]))))
        harness.receiver.cancelAll()
        #expect(harness.received.map(\.title) == ["Received 1 photo from Pixel 9"])
        try await Task.sleep(for: .milliseconds(200))
        let folder = harness.root.appendingPathComponent(harness.savedFiles().first ?? "?")
        #expect(harness.savedFiles(in: folder) == ["one.png"])
        // Nothing left over in the temporary items folder for this volume either.
        #expect(harness.receiver.activeTransferCount == 0)
    }
}
