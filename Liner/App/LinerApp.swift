import SwiftUI

@main
struct LinerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuBarView(spotify: appDelegate.spotify, settings: appDelegate.settings)
                .environment(\.openArtMode, ArtModeAction { appDelegate.artMode.show() })
        } label: {
            MenuBarLabel(spotify: appDelegate.spotify)
        }
        .menuBarExtraStyle(.window)
    }
}

/// Owns the long-lived objects, so the notch pill exists from launch,
/// not only after the menu bar panel is first opened.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let spotify = SpotifyController()
    let settings = AppSettings.shared
    lazy var artMode = ArtModeController(spotify: spotify)
    private var notchPill: NotchPillController?
    private var idleWatcher: IdleWatcher?
    private var lockScreenArt: LockScreenArtController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Turning lyrics back on loads them for the current track right away.
        settings.onShowLyricsChanged = { [weak self] _ in
            guard let self else { return }
            self.spotify.lyrics.reload(self.spotify.snapshot?.track)
        }
        notchPill = NotchPillController(spotify: spotify, settings: settings) { [weak self] in
            self?.artMode.show()
        }
        idleWatcher = IdleWatcher(spotify: spotify, artMode: artMode, settings: settings)
        LockScreenSafeguards.applyAtLaunch(settings)   // may switch the experiment off (macOS update / crash)
        lockScreenArt = LockScreenArtController(spotify: spotify, settings: settings)   // inert unless enabled
    }

    func applicationWillTerminate(_ notification: Notification) {
        lockScreenArt?.appWillTerminate()
    }
}
