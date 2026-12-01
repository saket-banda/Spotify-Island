import SwiftUI

@main
struct LinerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuBarView(spotify: appDelegate.spotify, settings: appDelegate.settings)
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
    let settings = AppSettings()
    private var notchPill: NotchPillController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        notchPill = NotchPillController(spotify: spotify, settings: settings)
    }
}
