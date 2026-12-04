import Foundation
import Observation

/// Bridge to an optional, separate "room lights" sync service (a script that sets a smart light to the
/// current album's color). Liner doesn't control the light itself: it only reads and writes two small JSON
/// files the service shares in ~/Library/Application Support/RoomLights/:
///   toggles.json  feature switches; Liner writes a key when a toggle changes, the service re-reads it within ~1 s
///   status.json   the service's heartbeat (rewritten every 1–5 s): effective features, last color, errors
/// If the heartbeat is stale or missing, the service isn't running and the toggles are shown disabled.
@MainActor
@Observable
final class RoomLights {
    static let shared = RoomLights()

    enum Feature: String, CaseIterable {
        case syncLights = "sync_lights"
        case brightness = "brightness_follows_song"
        case patterns = "multicolor_patterns"
        case speed = "speed_follows_song"
    }

    struct Status: Decodable {
        var updated: Double
        var features: [String: Bool]
        var spotify: String?
        var color: String?
        var lastSent: Double?
        var lightError: String?
        var audioError: String?
        /// The colors of the moving pattern the light is running, if any ("#rrggbb").
        var pattern: [String]?
        /// The chosen pattern effect, and every option the service offers (the service owns the list).
        var patternEffect: String?
        var patternEffects: [String]?
        /// "slow" / "medium" / "fast" while Speed Follows Song drives a pattern.
        var speed: String?

        enum CodingKeys: String, CodingKey {
            case updated, features, spotify, color, pattern
            case patternEffect = "pattern_effect", patternEffects = "pattern_effects", speed
            case lastSent = "last_sent", lightError = "light_error", audioError = "audio_error"
        }
    }

    private(set) var status: Status?
    /// Values just written, shown until the service's heartbeat catches up (avoids a toggle flicking back).
    private var pending: [Feature: (value: Bool, at: Date)] = [:]
    private var pendingEffect: (name: String, at: Date)?
    private var pollTask: Task<Void, Never>?

    private let dir = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Library/Application Support/RoomLights", directoryHint: .isDirectory)
    private var togglesURL: URL { dir.appending(path: "toggles.json") }
    private var statusURL: URL { dir.appending(path: "status.json") }

    /// The service rewrites its status at least every ~5 s while running.
    var isRunning: Bool {
        guard let status else { return false }
        return Date().timeIntervalSince1970 - status.updated < 15
    }

    func isOn(_ f: Feature) -> Bool {
        if let p = pending[f], Date().timeIntervalSince(p.at) < 4 { return p.value }
        return status?.features[f.rawValue] ?? false
    }

    func set(_ f: Feature, _ on: Bool) {
        pending[f] = (on, Date())
        if !write(key: f.rawValue, value: on) { pending[f] = nil }
    }

    /// The pattern effect in use (the one just picked, until the service's heartbeat confirms it).
    var effect: String? {
        if let p = pendingEffect, Date().timeIntervalSince(p.at) < 4 { return p.name }
        return status?.patternEffect
    }

    func setEffect(_ name: String) {
        pendingEffect = (name, Date())
        if !write(key: "pattern_effect", value: name) { pendingEffect = nil }
    }

    /// Merge one key into toggles.json, written atomically so the service never reads half a file.
    private func write(key: String, value: Any) -> Bool {
        var overrides = (try? JSONSerialization.jsonObject(with: Data(contentsOf: togglesURL))) as? [String: Any] ?? [:]
        overrides[key] = value
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: overrides, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: togglesURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// Poll the status file about once a second while the settings view is visible.
    func startWatching() {
        reload()
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                self?.reload()
            }
        }
    }

    func stopWatching() {
        pollTask?.cancel()
        pollTask = nil
    }

    private func reload() {
        status = (try? Data(contentsOf: statusURL)).flatMap { try? JSONDecoder().decode(Status.self, from: $0) }
    }
}
