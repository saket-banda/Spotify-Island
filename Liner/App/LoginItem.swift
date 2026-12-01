import Foundation
import ServiceManagement
import os

/// "Open Liner at Login" via Apple's SMAppService (shows in System Settings › General › Login Items).
/// macOS has no trigger for "start when Spotify starts", so Liner starts at login instead and
/// waits quietly until Spotify opens (SpotifyController already reacts to Spotify launching).
/// The registration itself is the source of truth; nothing is stored in UserDefaults.
enum LoginItem {
    private static let log = Logger(subsystem: "app.liner.Liner", category: "loginitem")

    static var status: SMAppService.Status { SMAppService.mainApp.status }

    /// On, or waiting for the user's approval in System Settings (which counts as "asked for").
    static var isRequested: Bool { status == .enabled || status == .requiresApproval }

    /// Turn it on or off. Throws if macOS refuses (the message is shown in settings).
    static func set(_ on: Bool) throws {
        if on {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
        log.notice("open at login → \(on, privacy: .public), status=\(String(describing: status), privacy: .public)")
    }

    static func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
