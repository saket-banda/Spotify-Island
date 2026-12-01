import SwiftUI

/// The black now-playing card (see reference/06-player-card-TARGET.png).
/// Used by the menu bar panel and by the expanded notch pill.
struct PlayerCard: View {
    let spotify: SpotifyController
    let snapshot: PlaybackSnapshot
    let track: Track

    var body: some View {
        VStack(spacing: 14) {
            header
            ProgressRow(snapshot: snapshot, track: track) { spotify.seek(to: $0) }
            controls
        }
        .foregroundStyle(.white)
    }

    private var header: some View {
        HStack(spacing: 14) {
            ArtworkView(image: spotify.artwork.image, cornerRadius: 12)
                .frame(width: 56, height: 56)
            VStack(alignment: .leading, spacing: 3) {
                Text(track.name)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                Text(track.artist)
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            PlayingGlyph(isPlaying: snapshot.state == .playing)
                .font(.system(size: 18, weight: .medium))
        }
    }

    private var controls: some View {
        ZStack {
            HStack(spacing: 38) {
                Button { spotify.previousTrack() } label: {
                    Image(systemName: "backward.fill").font(.system(size: 22))
                }
                .help("Previous")
                Button { spotify.playPause() } label: {
                    Image(systemName: snapshot.state == .playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 32))
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 38, height: 38)
                }
                .help(snapshot.state == .playing ? "Pause" : "Play")
                Button { spotify.nextTrack() } label: {
                    Image(systemName: "forward.fill").font(.system(size: 22))
                }
                .help("Next")
            }
            HStack {
                Spacer()
                Button { SystemSettings.openSoundOutput() } label: {
                    Image(systemName: "headphones")
                        .font(.system(size: 17))
                        .foregroundStyle(.white.opacity(0.45))
                }
                .help("Sound output")
            }
        }
        .buttonStyle(PressableButtonStyle())
    }
}

/// Cover art, or a neutral placeholder while it loads / when there is none.
struct ArtworkView: View {
    let image: NSImage?
    var cornerRadius: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        // Color.clear takes the proposed size, so a non-square image fills and is clipped to it.
        Color.clear
            .overlay {
                if let image {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                } else {
                    ZStack {
                        Color.white.opacity(0.12)
                        Image(systemName: "music.note").foregroundStyle(.white.opacity(0.5))
                    }
                }
            }
            .clipShape(shape)
            .animation(.easeInOut(duration: 0.25), value: image)
    }
}

/// Waveform glyph that animates while playing.
struct PlayingGlyph: View {
    let isPlaying: Bool

    var body: some View {
        Image(systemName: "waveform")
            .foregroundStyle(.white.opacity(0.6))
            .symbolEffect(.variableColor.iterative.dimInactiveLayers, options: .repeating, isActive: isPlaying)
    }
}

/// elapsed | scrubber | total
struct ProgressRow: View {
    let snapshot: PlaybackSnapshot
    let track: Track
    let onSeek: (Double) -> Void

    @State private var dragFraction: Double?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { ctx in
            let duration = max(track.duration, 0.001)
            let live = snapshot.position(at: ctx.date) / duration
            let fraction = min(max(dragFraction ?? live, 0), 1)
            HStack(spacing: 10) {
                Text((fraction * track.duration).mmss)
                    .frame(width: 34, alignment: .leading)
                Scrubber(fraction: fraction, isDragging: dragFraction != nil,
                         onChange: { dragFraction = $0 },
                         onEnd: { f in
                             onSeek(f * track.duration)
                             dragFraction = nil
                         })
                Text(track.duration.mmss)
                    .frame(width: 34, alignment: .trailing)
            }
            .font(.system(size: 11, weight: .medium).monospacedDigit())
            .foregroundStyle(.white.opacity(0.5))
        }
    }
}

/// Thin capsule that thickens on hover and can be dragged to seek.
struct Scrubber: View {
    let fraction: Double
    let isDragging: Bool
    let onChange: (Double) -> Void
    let onEnd: (Double) -> Void

    @State private var hovering = false

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let height: CGFloat = (isDragging || hovering) ? 7 : 5
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.16))
                Capsule()
                    .fill(.white.opacity(isDragging ? 0.85 : 0.55))
                    .frame(width: max(height, width * fraction))
            }
            .frame(height: height)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { onChange(min(max($0.location.x / width, 0), 1)) }
                    .onEnded { onEnd(min(max($0.location.x / width, 0), 1)) }
            )
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.15), value: height)
        }
        .frame(height: 16)
    }
}

struct PressableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? 0.86 : 1)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(.spring(duration: 0.2), value: configuration.isPressed)
    }
}

enum SystemSettings {
    static func openSoundOutput() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openAutomationPrivacy() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }
}
