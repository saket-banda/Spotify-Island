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
        /// How the service is launched, so Liner can stop/start it (nil when it isn't a launchd job).
        var service: Service?

        struct Service: Decodable, Equatable {
            var label: String
            var plist: String
        }

        enum CodingKeys: String, CodingKey {
            case updated, features, spotify, color, pattern, service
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

    // MARK: - stopping / starting the service (a launchd job the service names in status.json)

    /// Something went wrong stopping or starting the service, shown under the button.
    private(set) var serviceError: String?
    private(set) var serviceBusy = false

    /// The service's launchd job: from its status (stale too, after it was stopped) or the last one seen.
    var service: Status.Service? {
        if let s = status?.service, valid(s) { return s }
        guard let label = UserDefaults.standard.string(forKey: "roomLightsServiceLabel"),
              let plist = UserDefaults.standard.string(forKey: "roomLightsServicePlist") else { return nil }
        let s = Status.Service(label: label, plist: plist)
        return valid(s) ? s : nil
    }

    /// Only a plain launchd label and a plist in ~/Library/LaunchAgents named after it are ever used.
    private func valid(_ s: Status.Service) -> Bool {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_"))
        let agents = FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/LaunchAgents/\(s.label).plist").path
        return !s.label.isEmpty && s.label.unicodeScalars.allSatisfy(allowed.contains) && s.plist == agents
    }

    /// Stop the service (launchd unloads it, so it stays off) or start it again.
    func setServiceRunning(_ run: Bool) {
        guard let s = service, !serviceBusy else { return }
        serviceBusy = true
        serviceError = nil
        let domain = "gui/\(getuid())"
        // enable/disable is remembered by launchd, so a stopped service also stays off after the next login.
        let steps = run ? [["enable", "\(domain)/\(s.label)"], ["bootstrap", domain, s.plist]]
                        : [["disable", "\(domain)/\(s.label)"], ["bootout", "\(domain)/\(s.label)"]]
        Task.detached {
            var failed: String?
            for args in steps where failed == nil {
                let p = Process()
                p.executableURL = URL(filePath: "/bin/launchctl")
                p.arguments = args
                p.standardOutput = FileHandle.nullDevice
                p.standardError = FileHandle.nullDevice
                do {
                    try p.run()
                    p.waitUntilExit()
                    if p.terminationStatus != 0 { failed = "launchctl \(args[0]) exit \(p.terminationStatus)" }
                } catch {
                    failed = error.localizedDescription
                }
            }
            try? await Task.sleep(for: .seconds(run ? 3 : 1))   // give the heartbeat time to appear / go stale
            let result = failed
            await MainActor.run {
                self.serviceBusy = false
                self.serviceError = result.map { "Couldn't \(run ? "start" : "stop") the service (\($0))." }
                self.reload()
            }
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
        if let s = status?.service, valid(s) {           // remember it, so Start works even if status.json goes
            UserDefaults.standard.set(s.label, forKey: "roomLightsServiceLabel")
            UserDefaults.standard.set(s.plist, forKey: "roomLightsServicePlist")
        }
    }
}
