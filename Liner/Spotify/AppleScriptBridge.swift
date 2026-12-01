import Foundation

struct ScriptError: Error, Equatable {
    enum Phase: String { case create, compile, execute }

    var phase: Phase
    var code: Int
    var message: String

    // Error codes only describe what happened to *this script*. They never decide
    // whether Spotify is installed; SpotifyController checks that via NSWorkspace.

    /// -1743: Automation permission denied. -1744: permission would require asking the user.
    var isNotAuthorized: Bool { phase == .execute && (code == -1743 || code == -1744) }
    /// -600: app not running. -609: connection invalid (app quit mid-call).
    var isNotRunning: Bool { phase == .execute && (code == -600 || code == -609) }
    /// -1712: Apple Event timed out (e.g. Spotify still launching). Worth retrying.
    var isTransient: Bool { phase == .execute && code == -1712 }

    init(phase: Phase, code: Int, message: String) {
        self.phase = phase
        self.code = code
        self.message = message
    }

    init(phase: Phase, _ dict: NSDictionary?) {
        self.phase = phase
        code = (dict?[NSAppleScript.errorNumber] as? Int) ?? -1
        message = (dict?[NSAppleScript.errorMessage] as? String) ?? "Unknown AppleScript error"
    }

    var logDescription: String { "\(phase.rawValue) error \(code): \(message)" }
}

/// Runs AppleScript on one private serial queue so polling never blocks the UI.
/// NSAppleScript isn't thread-safe, so every script is created and run on `queue`.
final class AppleScriptBridge: @unchecked Sendable {
    private let queue = DispatchQueue(label: "app.liner.applescript", qos: .userInitiated)
    private var cache: [String: NSAppleScript] = [:]   // only touched on `queue`

    func run(_ source: String, cache shouldCache: Bool = false) async -> Result<String, ScriptError> {
        await withCheckedContinuation { cont in
            queue.async {
                cont.resume(returning: self.runSync(source, cache: shouldCache))
            }
        }
    }

    private func runSync(_ source: String, cache shouldCache: Bool) -> Result<String, ScriptError> {
        let script: NSAppleScript
        if let cached = cache[source] {
            script = cached
        } else {
            guard let s = NSAppleScript(source: source) else {
                return .failure(ScriptError(phase: .create, code: -1, message: "Couldn't create script"))
            }
            var err: NSDictionary?
            guard s.compileAndReturnError(&err) else { return .failure(ScriptError(phase: .compile, err)) }
            if shouldCache { cache[source] = s }
            script = s
        }
        var err: NSDictionary?
        let out = script.executeAndReturnError(&err)
        if let err { return .failure(ScriptError(phase: .execute, err)) }
        return .success(out.stringValue ?? "")
    }
}
