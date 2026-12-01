import Foundation
import Observation

/// User preferences, persisted in UserDefaults. One shared instance.
@MainActor
@Observable
final class AppSettings {
    static let shared = AppSettings()

    var showNotchPill: Bool {
        didSet { UserDefaults.standard.set(showNotchPill, forKey: Keys.showNotchPill) }
    }

    /// Fetch lyrics from LRCLIB and show them in art mode. When off, nothing is sent to LRCLIB.
    var showLyrics: Bool {
        didSet {
            UserDefaults.standard.set(showLyrics, forKey: Keys.showLyrics)
            if showLyrics != oldValue { onShowLyricsChanged?(showLyrics) }
        }
    }

    /// Minutes of no input (while Spotify plays) before art mode opens on every display. 0 = off.
    var idleMinutes: Int {
        didSet { UserDefaults.standard.set(idleMinutes, forKey: Keys.idleMinutes) }
    }

    /// EXPERIMENTAL, off by default: show art on the real lock screen (private SkyLight API).
    var lockScreenArt: Bool {
        didSet { UserDefaults.standard.set(lockScreenArt, forKey: Keys.lockScreenArt) }
    }

    /// Set by AppDelegate so turning lyrics back on loads them for the current track.
    @ObservationIgnored var onShowLyricsChanged: ((Bool) -> Void)?

    private init() {
        let d = UserDefaults.standard
        showNotchPill = d.object(forKey: Keys.showNotchPill) as? Bool ?? true
        showLyrics = d.object(forKey: Keys.showLyrics) as? Bool ?? true
        idleMinutes = d.object(forKey: Keys.idleMinutes) as? Int ?? 2
        lockScreenArt = d.object(forKey: Keys.lockScreenArt) as? Bool ?? false
    }

    private enum Keys {
        static let showNotchPill = "showNotchPill"
        static let showLyrics = "showLyrics"
        static let idleMinutes = "idleMinutes"
        static let lockScreenArt = "lockScreenArt"
    }
}
