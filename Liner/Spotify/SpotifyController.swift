import AppKit
import Observation
import os

/// Reads and controls the local Spotify desktop app through AppleScript.
/// It refreshes on Spotify's PlaybackStateChanged distributed notification and
/// polls as a backup (~1s while playing). It never launches Spotify on its own.
@MainActor
@Observable
final class SpotifyController {
    nonisolated static let bundleID = "com.spotify.client"

    private(set) var status: SpotifyStatus = .notRunning {
        didSet {
            if Self.kind(of: status) != Self.kind(of: oldValue) {
                Self.log.notice("status → \(Self.kind(of: self.status), privacy: .public)")
            }
        }
    }

    var snapshot: PlaybackSnapshot? {
        if case .connected(let s) = status { return s }
        return nil
    }

    /// Cover for the current track. Observable on its own.
    @ObservationIgnored let artwork = ArtworkLoader()

    /// Synced lyrics for the current track (LRCLIB). Observable on its own.
    @ObservationIgnored let lyrics = LyricsStore()

    @ObservationIgnored private let bridge = AppleScriptBridge()
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    @ObservationIgnored private var refreshInFlight = false

    init() {
        startObserving()
        startPolling()
    }

    static var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    // MARK: - Commands

    func playPause() {
        if var s = snapshot, s.state != .stopped {
            // Optimistic flip so the button responds instantly.
            s.position = s.position(at: .now)
            s.sampledAt = .now
            s.state = (s.state == .playing) ? .paused : .playing
            status = .connected(s)
        }
        send("playpause")
    }

    func nextTrack() { send("next track") }
    func previousTrack() { send("previous track") }

    func seek(to seconds: Double) {
        if var s = snapshot {
            s.position = seconds
            s.sampledAt = .now
            status = .connected(s)
        }
        send("set player position to \(Int(seconds.rounded()))")
    }

    /// Only called from an explicit user action ("Open Spotify" button).
    func launchSpotify() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    private func send(_ command: String) {
        guard Self.isRunning else { status = .notRunning; return }
        let source = """
        if application id "\(Self.bundleID)" is running then
            with timeout of 3 seconds
                tell application id "\(Self.bundleID)" to \(command)
            end timeout
        end if
        """
        Task {
            if case .failure(let e) = await bridge.run(source) { handle(e) }
            try? await Task.sleep(for: .milliseconds(150))
            refresh()
        }
    }

    // MARK: - Reading state

    func refresh() {
        guard Self.isRunning else {
            if NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleID) == nil {
                status = .notInstalled
            } else {
                status = .notRunning
            }
            return
        }
        guard !refreshInFlight else { return }
        refreshInFlight = true
        // Spotify is running but we have no reading yet (just launched, or macOS is
        // showing the Automation permission prompt, which blocks the script until answered).
        switch status {
        case .notRunning, .notInstalled: status = .connecting
        default: break
        }
        Task {
            let result = await bridge.run(Self.stateScript, cache: true)
            refreshInFlight = false
            switch result {
            case .success(let raw): apply(raw)
            case .failure(let e): handle(e)
            }
        }
    }

    private func apply(_ raw: String) {
        if raw == "notrunning" { status = .notRunning; return }
        if raw == "stopped" {
            status = .connected(PlaybackSnapshot(state: .stopped, track: nil, position: 0,
                                                 sampledAt: .now, shuffling: false, repeating: false, volume: 0))
            artwork.load(nil)
            lyrics.load(nil)
            return
        }
        let f = raw.components(separatedBy: Self.separator)
        guard f.count >= 11 else { status = .error("Unexpected reply from Spotify"); return }

        let track = Track(
            id: f[1],
            name: f[2],
            artist: f[3],
            album: f[4],
            duration: (Double(f[5]) ?? 0) / 1000,
            artworkURL: URL(string: f[7]).flatMap { $0.scheme == nil ? nil : $0 }
        )
        let snap = PlaybackSnapshot(
            state: PlayerState(rawValue: f[0]) ?? .paused,
            track: track,
            position: (Double(f[6]) ?? 0) / 1000,
            sampledAt: .now,
            shuffling: f[8] == "true",
            repeating: f[9] == "true",
            volume: Int(f[10]) ?? 0
        )
        status = .connected(snap)
        artwork.load(track.artworkURL)
        lyrics.load(track)
    }

    private func handle(_ e: ScriptError) {
        Self.log.error("AppleScript \(e.logDescription, privacy: .public)")
        if e.isNotAuthorized {
            status = .notAuthorized
        } else if e.isNotRunning || !Self.isRunning {
            status = .notRunning
        } else if e.isTransient {
            // Spotify is busy (often still launching). Keep the last state; next poll retries.
        } else if e.phase == .compile {
            // A bug in Liner's own script, not a Spotify problem.
            status = .error("Liner's AppleScript failed to compile (\(e.code)): \(e.message)")
        } else {
            status = .error("\(e.message) (\(e.code))")
        }
    }

    private static let log = Logger(subsystem: "app.liner.Liner", category: "spotify")

    private static func kind(of s: SpotifyStatus) -> String {
        switch s {
        case .notRunning: "notRunning"
        case .notInstalled: "notInstalled"
        case .connecting: "connecting"
        case .notAuthorized: "notAuthorized"
        case .error(let m): "error(\(m))"
        case .connected(let snap): "connected(\(snap.state.rawValue))"
        }
    }

    // MARK: - Scheduling

    private var pollInterval: Duration {
        switch status {
        case .connected(let s) where s.state == .playing: return .seconds(1)
        case .connected: return .seconds(3)
        case .notAuthorized: return .seconds(5)
        default: return .seconds(3)   // only an NSRunningApplication check, cheap
        }
    }

    private func startPolling() {
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.refresh()
                let interval = self.pollInterval
                try? await Task.sleep(for: interval)
            }
        }
    }

    private func startObserving() {
        let dnc = DistributedNotificationCenter.default()
        let token = dnc.addObserver(forName: .init("com.spotify.client.PlaybackStateChanged"),
                                    object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        observers.append((dnc, token))

        let wsnc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            let t = wsnc.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard app?.bundleIdentifier == SpotifyController.bundleID else { return }
                MainActor.assumeIsolated { self?.refresh() }
            }
            observers.append((wsnc, t))
        }
    }

    // MARK: - Script

    /// Record separator (ASCII 30) so titles containing tabs or commas don't break parsing.
    private static let separator = "\u{1E}"

    /// One round trip returns everything. Positions are sent as integer milliseconds
    /// so the user's locale (decimal comma) can't break number parsing.
    /// Use long, unambiguous variable names: short ones like `st` are reserved
    /// in AppleScript ("1st") and fail to compile with -2741.
    /// The 3s timeout stops a Spotify that's still launching from freezing the script queue.
    /// After editing, check it compiles: scripts/check-applescript.sh
    static let stateScript = """
    if application id "com.spotify.client" is running then
        with timeout of 3 seconds
            tell application id "com.spotify.client"
                set fieldSep to character id 30
                set playerStateText to (player state as string)
                if playerStateText is "stopped" then return "stopped"
                set currentTrackRef to current track
                set artworkText to ""
                try
                    set artworkText to (artwork url of currentTrackRef)
                end try
                set positionMs to ((player position) * 1000) as integer
                return playerStateText & fieldSep & (id of currentTrackRef) & fieldSep & (name of currentTrackRef) & fieldSep & (artist of currentTrackRef) & fieldSep & (album of currentTrackRef) & fieldSep & ((duration of currentTrackRef) as string) & fieldSep & (positionMs as string) & fieldSep & artworkText & fieldSep & (shuffling as string) & fieldSep & (repeating as string) & fieldSep & ((sound volume) as string)
            end tell
        end timeout
    else
        return "notrunning"
    end if
    """
}
