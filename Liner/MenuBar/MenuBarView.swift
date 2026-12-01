import SwiftUI

struct MenuBarLabel: View {
    let spotify: SpotifyController

    var body: some View {
        if let s = spotify.snapshot, let t = s.track, s.state == .playing {
            Image(systemName: "music.note")
            Text(Self.short(t.name))
        } else {
            Image(systemName: "music.note")
        }
    }

    static func short(_ s: String, max: Int = 24) -> String {
        s.count <= max ? s : String(s.prefix(max - 1)) + "…"
    }
}

struct MenuBarView: View {
    let spotify: SpotifyController

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            content
            Divider()
            HStack {
                Spacer()
                Button("Quit Liner") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
            }
        }
        .padding(14)
        .frame(width: 300)
    }

    @ViewBuilder private var content: some View {
        switch spotify.status {
        case .notRunning:
            message("Spotify isn't running", "Start Spotify to see what's playing.")
            Button("Open Spotify") { spotify.launchSpotify() }
        case .notInstalled:
            message("Spotify isn't installed", "Liner needs the Spotify desktop app.")
        case .connecting:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                message("Connecting to Spotify…",
                        "If macOS asks whether Liner may control Spotify, click Allow.")
            }
        case .notAuthorized:
            message("Liner can't control Spotify",
                    "Allow it in System Settings › Privacy & Security › Automation › Liner › Spotify.")
            Button("Open Automation Settings") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                    NSWorkspace.shared.open(url)
                }
            }
        case .error(let msg):
            message("Something went wrong", msg)
        case .connected(let snap):
            if let track = snap.track {
                NowPlayingSection(spotify: spotify, snapshot: snap, track: track)
            } else {
                message("Nothing playing", "Pick something in Spotify.")
            }
        }
    }

    private func message(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            Text(detail).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct NowPlayingSection: View {
    let spotify: SpotifyController
    let snapshot: PlaybackSnapshot
    let track: Track

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(track.name).font(.headline).lineLimit(2)
                Text(track.artist).foregroundStyle(.secondary).lineLimit(1)
                Text(track.album).font(.caption).foregroundStyle(.tertiary).lineLimit(1)
            }

            TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                let pos = snapshot.position(at: ctx.date)
                VStack(spacing: 2) {
                    ProgressView(value: track.duration > 0 ? pos / track.duration : 0)
                        .progressViewStyle(.linear)
                    HStack {
                        Text(pos.mmss)
                        Spacer()
                        Text("-" + max(0, track.duration - pos).mmss)
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 28) {
                Spacer()
                Button { spotify.previousTrack() } label: { Image(systemName: "backward.fill") }
                Button { spotify.playPause() } label: {
                    Image(systemName: snapshot.state == .playing ? "pause.fill" : "play.fill")
                        .font(.title2)
                }
                .keyboardShortcut(.space, modifiers: [])
                Button { spotify.nextTrack() } label: { Image(systemName: "forward.fill") }
                Spacer()
            }
            .buttonStyle(.plain)
            .font(.title3)
        }
    }
}
