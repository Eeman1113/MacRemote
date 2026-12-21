import MacRemoteKit
import SwiftUI

struct MediaView: View {
    @Environment(RemoteClient.self) private var client
    @Binding var selection: Tabs

    var body: some View {
        Group {
            if client.isConnected {
                NowPlayingScreen()
            } else {
                NotConnectedView(selection: $selection)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { ArtworkBackdrop() }
    }
}

/// Blurred artwork behind the player, like Music's full-screen player. Falls back to the app gradient.
private struct ArtworkBackdrop: View {
    @Environment(RemoteClient.self) private var client

    var body: some View {
        ZStack {
            Color.clear.remoteBackground()
            if let image = client.artwork?.image {
                // Overlay on a flexible view so the image can't grow the layout past the screen.
                Color.clear
                    .overlay {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .blur(radius: 60, opaque: true)
                            .saturation(1.4)
                    }
                    .overlay(Color.black.opacity(0.25))
                    .clipped()
                    .ignoresSafeArea()
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.6), value: client.artwork?.id)
    }
}

private struct NowPlayingScreen: View {
    @Environment(RemoteClient.self) private var client

    private var track: NowPlaying? { client.hostState?.nowPlaying }

    private var isWideArtwork: Bool {
        guard let size = client.artwork?.image.size, size.height > 0 else { return false }
        return size.width / size.height > 1.2
    }

    var body: some View {
        VStack(spacing: 0) {
            ConnectionPill()
                .padding(.top, 8)

            Spacer(minLength: 16)

            ArtworkView(image: client.artwork?.image, isPlaying: track?.isPlaying ?? false)
                .padding(.horizontal, isWideArtwork ? 20 : 36)

            Spacer(minLength: 20)

            VStack(spacing: 22) {
                TrackInfo(track: track)
                if let track, track.duration != nil {
                    ScrubberView(track: track) { client.send(.seek(position: $0)) }
                }
                TransportControls(isPlaying: track?.isPlaying ?? false)
                VolumeControl()
            }
            .padding(.horizontal, 28)

            if let hint = client.hostState?.playerHint, track == nil || track?.appName == "Spotify" || track?.appName == "Music" {
                Label(hint, systemImage: "play.rectangle")
                    .font(.footnote)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassEffect(.regular.tint(.orange.opacity(0.15)), in: .rect(cornerRadius: 20))
                    .padding(.horizontal, 20)
                    .padding(.top, 16)
            }

            if client.hostState?.permissions.canPostEvents == false {
                PermissionHint()
                    .padding(.horizontal, 20)
                    .padding(.top, 16)
            }

            Spacer(minLength: 24)
        }
    }
}

private struct ArtworkView: View {
    let image: UIImage?
    let isPlaying: Bool

    /// Video thumbnails (YouTube) are shown as a 16:9 card; album art stays square.
    private var aspectRatio: CGFloat {
        guard let size = image?.size, size.height > 0, size.width / size.height > 1.2 else { return 1 }
        return 16 / 9
    }

    var body: some View {
        // A fixed-shape container with the image as an overlay: `scaledToFill` can then crop,
        // but never widen the screen.
        Color.clear
            .aspectRatio(aspectRatio, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "music.note")
                        .font(.system(size: 80, weight: .light))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .glassEffect(.regular, in: .rect(cornerRadius: 28))
                }
            }
            .clipShape(.rect(cornerRadius: aspectRatio == 1 ? 28 : 22))
            .shadow(color: .black.opacity(image == nil ? 0 : 0.35), radius: 30, y: 16)
            .scaleEffect(isPlaying ? 1 : 0.9)
            .animation(.spring(response: 0.5, dampingFraction: 0.7), value: isPlaying)
            .animation(.smooth, value: aspectRatio)
            .accessibilityHidden(true)
    }
}

private struct TrackInfo: View {
    let track: NowPlaying?

    var body: some View {
        VStack(spacing: 4) {
            Text(track?.title ?? "Nothing Playing")
                .font(.title2.weight(.bold))
                .lineLimit(2)
                .minimumScaleFactor(0.85)
            Group {
                if let track {
                    Text([track.artist, track.album].compactMap(\.self).joined(separator: " — ").nilIfEmpty ?? track.appName)
                } else {
                    Text("Media keys work with any app — Music, Spotify, browsers, VLC.")
                }
            }
            .font(.body)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            if let app = track?.appName {
                Label(app, systemImage: Self.symbol(for: app))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .glassEffect(.regular, in: .capsule)
                    .padding(.top, 6)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private static func symbol(for app: String) -> String {
        switch app {
        case "Spotify": "waveform"
        case "Chrome", "Safari": "play.rectangle.fill"
        default: "music.note"
        }
    }
}

/// Timeline with a locally extrapolated position, so it moves smoothly between host updates.
private struct ScrubberView: View {
    let track: NowPlaying
    let seek: (Double) -> Void

    @State private var dragValue: Double?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let duration = max(track.duration ?? 1, 1)
            let position = dragValue ?? track.estimatedPosition(at: context.date) ?? 0
            VStack(spacing: 4) {
                Slider(value: Binding(get: { position }, set: { dragValue = $0 }), in: 0...duration) { editing in
                    if !editing, let value = dragValue {
                        seek(value)
                        // Keep showing the target until the host reports the new position.
                        Task {
                            try? await Task.sleep(for: .seconds(1.2))
                            dragValue = nil
                        }
                    }
                }
                .disabled(!track.canSeek)
                .tint(.primary)
                HStack {
                    Text(Duration.seconds(position).formatted(.time(pattern: .minuteSecond)))
                    Spacer()
                    Text("-" + Duration.seconds(max(0, duration - position)).formatted(.time(pattern: .minuteSecond)))
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Playback position")
    }
}

private struct TransportControls: View {
    @Environment(RemoteClient.self) private var client
    let isPlaying: Bool

    var body: some View {
        GlassEffectContainer(spacing: 24) {
            HStack(spacing: 28) {
                GlassCircleButton(systemImage: "backward.fill", size: 64, accessibilityLabel: "Previous") {
                    client.send(.previousTrack)
                }
                GlassCircleButton(systemImage: isPlaying ? "pause.fill" : "play.fill", size: 88,
                                  tint: .accentColor.opacity(0.35), accessibilityLabel: isPlaying ? "Pause" : "Play") {
                    client.send(.playPause)
                }
                GlassCircleButton(systemImage: "forward.fill", size: 64, accessibilityLabel: "Next") {
                    client.send(.nextTrack)
                }
            }
        }
    }
}

/// System volume slider that stays responsive while dragging and syncs with the Mac otherwise.
struct VolumeControl: View {
    @Environment(RemoteClient.self) private var client
    @State private var dragValue: Double?
    @State private var lastSent = Date.distantPast

    private var isMuted: Bool { client.hostState?.isMuted ?? false }

    var body: some View {
        let volume = dragValue ?? client.hostState?.volume ?? 0
        HStack(spacing: 12) {
            Button {
                client.send(.toggleMute)
            } label: {
                Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.fill")
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isMuted ? "Unmute" : "Mute")

            Slider(value: Binding(get: { volume }, set: { newValue in
                dragValue = newValue
                // Throttle to ~20 updates a second while dragging.
                if Date().timeIntervalSince(lastSent) > 0.05 {
                    lastSent = Date()
                    client.send(.setVolume(newValue))
                }
            }), in: 0...1) { editing in
                if !editing, let value = dragValue {
                    client.send(.setVolume(value))
                    Task {
                        try? await Task.sleep(for: .seconds(0.8))
                        dragValue = nil
                    }
                }
            }
            .tint(.primary)
            .disabled(client.hostState?.volume == nil)
            .accessibilityLabel("Mac volume")

            Image(systemName: "speaker.wave.3.fill")
                .frame(width: 28)
                .accessibilityHidden(true)
        }
        .foregroundStyle(.secondary)
        .opacity(isMuted ? 0.6 : 1)
    }
}

/// Compact player shown above the tab bar on the other tabs.
struct MiniPlayer: View {
    @Environment(RemoteClient.self) private var client

    var body: some View {
        let track = client.hostState?.nowPlaying
        HStack(spacing: 12) {
            Group {
                if let image = client.artwork?.image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "music.note").foregroundStyle(.secondary)
                }
            }
            .frame(width: 32, height: 32)
            .clipShape(.rect(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 0) {
                Text(track?.title ?? "Not Playing").font(.subheadline.weight(.semibold)).lineLimit(1)
                if let artist = track?.artist {
                    Text(artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Button("Play/Pause", systemImage: track?.isPlaying == true ? "pause.fill" : "play.fill") { client.send(.playPause) }
                .labelStyle(.iconOnly)
                .contentTransition(.symbolEffect(.replace))
            Button("Next", systemImage: "forward.fill") { client.send(.nextTrack) }
                .labelStyle(.iconOnly)
        }
        .font(.title3)
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
