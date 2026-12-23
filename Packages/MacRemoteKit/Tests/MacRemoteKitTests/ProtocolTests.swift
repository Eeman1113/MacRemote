import Foundation
import Testing
@testable import MacRemoteKit

@Suite("Wire protocol")
struct ProtocolTests {
    static let allCommands: [RemoteCommand] = [
        .playPause, .nextTrack, .previousTrack, .seek(position: 42.5),
        .setVolume(0.5), .stepVolume(-0.0625), .setMuted(true), .toggleMute,
        .movePointer(dx: 3, dy: -4), .movePointerTo(display: 1, x: 0.25, y: 1), .mouseButton(.right, .click), .mouseButton(.left, .down), .scroll(dx: 0, dy: 12),
        .key(code: MacKeyCode.tab, modifiers: [.command, .shift]), .typeText("héllo 👋"),
        .launchApp(bundleID: "com.spotify.client"), .activateApp(bundleID: "com.apple.Music"),
        .lockScreen, .sleep, .displaySleep, .brightness(up: true),
    ]

    @Test("Every command round-trips through JSON", arguments: allCommands)
    func roundTrip(_ command: RemoteCommand) throws {
        let data = try WireCoding.encode(command)
        #expect(try WireCoding.decode(RemoteCommand.self, from: data) == command)
    }

    @Test("Command JSON uses stable tags and keys")
    func stableJSON() throws {
        func json(_ command: RemoteCommand) throws -> String {
            String(decoding: try WireCoding.encode(command), as: UTF8.self)
        }
        #expect(try json(.playPause) == #"{"type":"media.playPause"}"#)
        #expect(try json(.movePointer(dx: 1.5, dy: -2)) == #"{"dx":1.5,"dy":-2,"type":"pointer.move"}"#)
        #expect(try json(.key(code: 0x30, modifiers: [.shift, .command])) == #"{"code":48,"modifiers":["command","shift"],"type":"keyboard.key"}"#)
        #expect(try json(.mouseButton(.left, .click)) == #"{"action":"click","button":"left","type":"pointer.button"}"#)
    }

    @Test("Unknown tags are rejected")
    func unknownTag() {
        #expect(throws: DecodingError.self) {
            try WireCoding.decode(RemoteCommand.self, from: Data(#"{"type":"shell.exec","cmd":"rm -rf /"}"#.utf8))
        }
        #expect(throws: DecodingError.self) {
            try WireCoding.decode(KeyModifiers.self, from: Data(#"["hyper"]"#.utf8))
        }
    }

    @Test("Wire messages round-trip")
    func wireMessages() throws {
        let state = HostState(hostName: "Mac", volume: 0.3, isMuted: false,
                              nowPlaying: NowPlaying(appName: "Music", bundleID: "com.apple.Music", title: "Song", isPlaying: true,
                                                     position: 10, duration: 200, canSeek: true, sampledAt: Date(timeIntervalSince1970: 1000)),
                              frontmostBundleID: "com.apple.finder", permissions: HostPermissions(canPostEvents: true))
        let messages: [WireMessage] = [
            .command(CommandEnvelope(command: .playPause)),
            .response(CommandResponse(id: UUID(), error: RemoteError(.permissionDenied, "nope"))),
            .state(state),
            .apps([AppInfo(bundleID: "com.apple.Music", name: "Music", isRunning: true, canLaunch: true, icon: Data([1, 2, 3]))]),
            .artwork(Artwork(id: "abc", jpeg: Data([0xFF, 0xD8]))),
            .ping(7), .pong(7), .goodbye(reason: "bye"),
        ]
        for message in messages {
            #expect(try WireCoding.decode(WireMessage.self, from: WireCoding.encode(message)) == message)
        }
    }

    @Test("Handshake messages round-trip")
    func handshakeMessages() throws {
        let messages: [HandshakeMessage] = [
            .pairRequest(PairRequest(protocolVersion: 1, deviceID: UUID(), deviceName: "iPhone", commitment: Data(count: 32))),
            .pairChallenge(PairChallenge(hostID: UUID(), hostName: "Mac", publicKey: Data(count: 32), nonce: Data(count: 32))),
            .pairReveal(PairReveal(publicKey: Data(count: 32), nonce: Data(count: 32))),
            .pairConfirm, .pairResult(accepted: true),
            .hello(ClientHello(protocolVersion: 1, deviceID: UUID(), nonce: Data(count: 32))),
            .challenge(ServerChallenge(hostID: UUID(), hostName: "Mac", nonce: Data(count: 32), proof: Data(count: 32))),
            .finish(ClientFinish(proof: Data(count: 32))), .authenticated,
            .failure(HandshakeFailure(.unknownDevice, "x")),
        ]
        for message in messages {
            #expect(try WireCoding.decode(HandshakeMessage.self, from: WireCoding.encode(message)) == message)
        }
    }

    @Test("High-frequency commands don't request responses")
    func envelopeDefaults() {
        #expect(CommandEnvelope(command: .movePointer(dx: 1, dy: 1)).wantsResponse == false)
        #expect(CommandEnvelope(command: .scroll(dx: 1, dy: 1)).wantsResponse == false)
        #expect(CommandEnvelope(command: .playPause).wantsResponse == true)
    }

    @Test("Now-playing position is extrapolated only while playing")
    func positionEstimate() {
        let start = Date(timeIntervalSince1970: 0)
        var track = NowPlaying(appName: "Music", bundleID: "x.y", title: "T", isPlaying: true, position: 10, duration: 12, sampledAt: start)
        #expect(track.estimatedPosition(at: start.addingTimeInterval(1)) == 11)
        #expect(track.estimatedPosition(at: start.addingTimeInterval(100)) == 12)
        track.isPlaying = false
        #expect(track.estimatedPosition(at: start.addingTimeInterval(5)) == 10)
    }
}

@Suite("Command validation")
struct ValidationTests {
    @Test("Valid commands pass", arguments: ProtocolTests.allCommands)
    func valid(_ command: RemoteCommand) throws {
        try command.validate()
    }

    @Test("Out-of-range and malformed payloads are rejected", arguments: [
        RemoteCommand.setVolume(1.5), .setVolume(-0.1), .setVolume(.nan), .stepVolume(2),
        .movePointer(dx: .infinity, dy: 0), .movePointerTo(display: 1, x: 1.5, y: 0), .movePointerTo(display: 1, x: .nan, y: 0), .movePointer(dx: 10_000, dy: 0), .scroll(dx: 0, dy: -.infinity),
        .seek(position: -1), .seek(position: .nan),
        .key(code: 0x7F, modifiers: []), .key(code: 999, modifiers: [.command]),
        .typeText(""), .typeText(String(repeating: "a", count: 1001)), .typeText("a\u{7}b"),
        .launchApp(bundleID: "../../bin/sh"), .launchApp(bundleID: "nodots"), .activateApp(bundleID: "com.évil.app"),
    ])
    func invalid(_ command: RemoteCommand) {
        #expect(throws: RemoteError.self) { try command.validate() }
    }

    @Test("Newlines and tabs are allowed in typed text")
    func newlines() throws {
        try RemoteCommand.typeText("line one\nline\ttwo").validate()
    }

    @Test("ANSI key lookup is case-insensitive")
    func keyLookup() {
        #expect(MacKeyCode.code(for: "C") == 0x08)
        #expect(MacKeyCode.code(for: "c") == 0x08)
        #expect(MacKeyCode.code(for: "é") == nil)
    }
}
