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

/// The menu bar panel: a black player card (reference/06-player-card-TARGET.png).
/// No visible Quit button. Quit is on right-click and ⌘Q.
struct MenuBarView: View {
    let spotify: SpotifyController
    let settings: AppSettings
    @Environment(\.openArtMode) private var openArtMode

    var body: some View {
        content
            .padding(.horizontal, 22)
            .padding(.top, 20)
            .padding(.bottom, 18)
            .frame(width: 360)
            .background(Color.black)
            .environment(\.colorScheme, .dark)
            .contextMenu {
                Button("Art Mode") { openArtMode() }
                Toggle("Show Notch Pill", isOn: Bindable(settings).showNotchPill)
                Toggle("Show Lyrics in Art Mode", isOn: Bindable(settings).showLyrics)
                Divider()
                Button("Quit Liner") { NSApp.terminate(nil) }
            }
            .background { hiddenShortcuts }
    }

    @ViewBuilder private var content: some View {
        switch spotify.status {
        case .notRunning:
            message("Spotify isn't running", "Start Spotify to see what's playing.") {
                Button("Open Spotify") { spotify.launchSpotify() }
            }
        case .notInstalled:
            message("Spotify isn't installed", "Liner needs the Spotify desktop app.")
        case .connecting:
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                message("Connecting to Spotify…",
                        "If macOS asks whether Liner may control Spotify, click Allow.")
            }
        case .notAuthorized:
            message("Liner can't control Spotify",
                    "Allow it in System Settings › Privacy & Security › Automation › Liner › Spotify.") {
                Button("Open Automation Settings") { SystemSettings.openAutomationPrivacy() }
            }
        case .error(let msg):
            message("Something went wrong", msg)
        case .connected(let snap):
            if let track = snap.track {
                PlayerCard(spotify: spotify, snapshot: snap, track: track)
            } else {
                message("Nothing playing", "Pick something in Spotify.")
            }
        }
    }

    private func message(_ title: String, _ detail: String,
                         @ViewBuilder action: () -> some View = { EmptyView() }) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                Text(detail).font(.system(size: 13)).foregroundStyle(.white.opacity(0.55))
                    .fixedSize(horizontal: false, vertical: true)
            }
            action()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Invisible buttons that only exist for their keyboard shortcuts.
    private var hiddenShortcuts: some View {
        ZStack {
            Button("") { NSApp.terminate(nil) }.keyboardShortcut("q")
            Button("") { spotify.playPause() }.keyboardShortcut(.space, modifiers: [])
        }
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
