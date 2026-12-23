import AppKit
import ServiceManagement
import os

/// "Open Liner at Login", plus "come back after a crash".
///
/// Both come from one launchd agent, `~/Library/LaunchAgents/app.liner.Liner.agent.plist`:
/// `RunAtLoad` starts Liner at login, and `KeepAlive/SuccessfulExit = false` restarts it only when
/// it dies abnormally (a crash or a force quit). A normal quit exits with status 0, so it stays closed.
/// (`SMAppService.mainApp` can only do the login half.)
///
/// launchd only watches a copy it started itself, so a copy opened any other way (Finder,
/// Spotlight, `open`) hands over to the agent at launch and exits: see `handOffToAgentIfNeeded`.
/// The plist is the source of truth; nothing is stored in UserDefaults.
enum LoginItem {
    private static let log = Logger(subsystem: "app.liner.Liner", category: "loginitem")
    private static let label = "app.liner.Liner.agent"
    private static let installedPath = "/Applications/Liner.app"
    private static let plistURL = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Library/LaunchAgents/\(label).plist")

    /// Only the installed app may register itself, never a build in the project folder.
    private static var isInstalledCopy: Bool { Bundle.main.bundlePath == installedPath }
    private static var isAgentCopy: Bool { ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] == label }

    static var isRequested: Bool { FileManager.default.fileExists(atPath: plistURL.path) }

    /// Registered, but switched off by the user in System Settings › Login Items.
    static var needsApproval: Bool {
        isRequested && SMAppService.statusForLegacyPlist(at: plistURL) == .requiresApproval
    }

    /// Turn it on or off. Throws if the file can't be written (the message is shown in settings).
    /// Turning it on restarts Liner under launchd. Turning it off leaves the running copy alone.
    @MainActor
    static func set(_ on: Bool) throws {
        if on {
            guard isInstalledCopy else { throw NotInstalled() }
            try writePlist()
            log.notice("open at login → true")
            if !isAgentCopy, startAgent() { NSApp.terminate(nil) }
        } else {
            if isRequested { try FileManager.default.removeItem(at: plistURL) }
            log.notice("open at login → false")
        }
    }

    /// Call before the app's UI exists. Doesn't return if the agent took over.
    static func handOffToAgentIfNeeded() {
        guard isInstalledCopy else { return }
        // Earlier versions used SMAppService.mainApp; move that choice over so Liner isn't started twice.
        if SMAppService.mainApp.status == .enabled {
            do {
                try writePlist()
                try SMAppService.mainApp.unregister()
            } catch {
                log.error("moving the old login item failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        guard isRequested, !isAgentCopy else { return }
        if startAgent() { exit(0) }
        log.error("couldn't start the agent; running without crash relaunch")
    }

    static func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    private struct NotInstalled: LocalizedError {
        var errorDescription: String? { "Liner has to be in the Applications folder." }
    }

    private static func writePlist() throws {
        let job: [String: Any] = [
            "Label": label,
            "ProgramArguments": ["\(installedPath)/Contents/MacOS/Liner"],
            "RunAtLoad": true,
            "KeepAlive": ["SuccessfulExit": false],
            "ProcessType": "Interactive",               // not throttled like a background job
            "LimitLoadToSessionType": "Aqua",
            "AssociatedBundleIdentifiers": ["app.liner.Liner"],   // shown as Liner in Login Items
        ]
        try FileManager.default.createDirectory(at: plistURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: job, format: .xml, options: 0)
            .write(to: plistURL, options: .atomic)
    }

    /// Start the agent: `kickstart` if launchd already has it loaded, otherwise load it (RunAtLoad starts it).
    private static func startAgent() -> Bool {
        let domain = "gui/\(getuid())"
        return launchctl("kickstart", "\(domain)/\(label)") || launchctl("bootstrap", domain, plistURL.path)
    }

    private static func launchctl(_ args: String...) -> Bool {
        let p = Process()
        p.executableURL = URL(filePath: "/bin/launchctl")
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        p.waitUntilExit()
        log.notice("launchctl \(args[0], privacy: .public) → \(p.terminationStatus)")
        return p.terminationStatus == 0
    }
}
