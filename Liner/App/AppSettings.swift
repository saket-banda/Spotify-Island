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

    /// Set by AppDelegate so turning lyrics back on loads them for the current track.
    @ObservationIgnored var onShowLyricsChanged: ((Bool) -> Void)?

    private init() {
        let d = UserDefaults.standard
        showNotchPill = d.object(forKey: Keys.showNotchPill) as? Bool ?? true
        showLyrics = d.object(forKey: Keys.showLyrics) as? Bool ?? true
    }

    private enum Keys {
        static let showNotchPill = "showNotchPill"
        static let showLyrics = "showLyrics"
    }
}
