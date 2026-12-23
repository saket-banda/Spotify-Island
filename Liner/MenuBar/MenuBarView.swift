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

/// The menu bar panel: a black player card (reference/06-player-card-TARGET.png), with a gear
/// button (top-right) that swaps in the settings view.
///
/// Settings live in the panel, not a context menu: context menus on a MenuBarExtra `.window`
/// panel never open (the owner couldn't reach them with a two-finger click or Control-click).
struct MenuBarView: View {
    let spotify: SpotifyController
    let settings: AppSettings
    @Environment(\.openArtMode) private var openArtMode
    @State private var showingSettings = false

    var body: some View {
        Group {
            if showingSettings {
                SettingsPanel(settings: settings,
                              onBack: { withAnimation(.easeInOut(duration: 0.2)) { showingSettings = false } },
                              onArtMode: { showingSettings = false; openArtMode() })
                    .transition(.opacity)
            } else {
                content
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 20)
        .padding(.bottom, 18)
        .frame(width: 360)
        .background(Color.black)
        .overlay(alignment: .topTrailing) {
            if !showingSettings {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { showingSettings = true }
                } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.45))
                        .padding(8)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressableButtonStyle())
                .help("Settings")
                .padding(.top, 2)
                .padding(.trailing, 4)
            }
        }
        .environment(\.colorScheme, .dark)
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
                    .padding(.top, 6)        // room for the gear above the waveform glyph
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
        .padding(.trailing, 20)              // don't run under the gear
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

/// All of Liner's settings, shown inside the menu bar panel.
private struct SettingsPanel: View {
    let settings: AppSettings
    let onBack: () -> Void
    let onArtMode: () -> Void

    // Mirrors the system's login-item registration (refreshed whenever settings opens).
    @State private var openAtLogin = LoginItem.isRequested
    @State private var loginNeedsApproval = LoginItem.needsApproval
    @State private var loginError: String?

    private func setOpenAtLogin(_ on: Bool) {
        do {
            try LoginItem.set(on)
            loginError = nil
        } catch {
            loginError = "Couldn't change this: \(error.localizedDescription)"
        }
        refreshLoginItem()
    }

    private func refreshLoginItem() {
        openAtLogin = LoginItem.isRequested
        loginNeedsApproval = LoginItem.needsApproval
    }

    var body: some View {
        @Bindable var settings = settings
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 6) {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressableButtonStyle())
                .help("Back")
                Text("Settings").font(.system(size: 15, weight: .semibold))
                Spacer()
            }

            Button(action: onArtMode) {
                Label("Open Art Mode", systemImage: "photo.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .buttonStyle(PressableButtonStyle())

            VStack(alignment: .leading, spacing: 6) {
                Text("Art Mode When Idle").font(.system(size: 13, weight: .medium))
                Picker("Art Mode When Idle", selection: $settings.idleMinutes) {
                    Text("Off").tag(0)
                    Text("1 min").tag(1)
                    Text("2 min").tag(2)
                    Text("5 min").tag(5)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Text("Opens on all displays after this long without input while music plays.")
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 4) {
                Toggle("Show on Lock Screen (Experimental)", isOn: $settings.lockScreenArt)
                    .toggleStyle(.switch)
                    .font(.system(size: 13, weight: .medium))
                if let reason = settings.lockScreenDisabledReason {
                    Label(reason, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Display-only. Turns itself off after major macOS updates until you check it again.")
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Divider().overlay(.white.opacity(0.15))

            VStack(alignment: .leading, spacing: 4) {
                Toggle("Open Liner at Login", isOn: Binding(get: { openAtLogin }, set: { setOpenAtLogin($0) }))
                    .toggleStyle(.switch)
                    .font(.system(size: 13, weight: .medium))
                if let loginError {
                    Label(loginError, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 11)).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                } else if loginNeedsApproval {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("macOS needs your OK: allow Liner under Login Items.", systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 11)).foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Open Login Items Settings") { LoginItem.openSystemSettings() }
                            .font(.system(size: 11))
                    }
                } else {
                    Text("Liner waits in the menu bar until Spotify opens, and comes back by itself after a crash. Turning this on restarts Liner.")
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .onAppear(perform: refreshLoginItem)

            Toggle("Show Notch Pill", isOn: $settings.showNotchPill)
                .toggleStyle(.switch).font(.system(size: 13))
            Toggle("Show Lyrics in Art Mode", isOn: $settings.showLyrics)
                .toggleStyle(.switch).font(.system(size: 13))

            Divider().overlay(.white.opacity(0.15))

            RoomLightsSection(lights: RoomLights.shared)

            Divider().overlay(.white.opacity(0.15))

            Button { NSApp.terminate(nil) } label: {
                Text("Quit Liner").font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressableButtonStyle())
        }
        .foregroundStyle(.white)
    }
}
