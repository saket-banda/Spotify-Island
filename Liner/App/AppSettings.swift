import Foundation
import Observation

/// User preferences, persisted in UserDefaults.
@MainActor
@Observable
final class AppSettings {
    var showNotchPill: Bool {
        didSet { UserDefaults.standard.set(showNotchPill, forKey: Keys.showNotchPill) }
    }

    init() {
        showNotchPill = UserDefaults.standard.object(forKey: Keys.showNotchPill) as? Bool ?? true
    }

    private enum Keys {
        static let showNotchPill = "showNotchPill"
    }
}
