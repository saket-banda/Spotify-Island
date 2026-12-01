import AppKit
import os

/// Opens art mode on every display after the Mac has been idle for the chosen delay while
/// Spotify is playing. Any input closes it again (ArtModeController's idle mode).
///
/// It never holds power assertions: the display still sleeps and the Mac still locks on its
/// own schedule. The overlay only appears in the window between the idle delay and display
/// sleep. It also stays away while the screen is locked or asleep, or while another app keeps
/// the display awake (video, presentations).
@MainActor
final class IdleWatcher {
    private let spotify: SpotifyController
    private let artMode: ArtModeController
    private let settings: AppSettings
    private var loop: Task<Void, Never>?
    private var lockObserver: NSObjectProtocol?
    private static let log = Logger(subsystem: "app.liner.Liner", category: "idle")

    init(spotify: SpotifyController, artMode: ArtModeController, settings: AppSettings) {
        self.spotify = spotify
        self.artMode = artMode
        self.settings = settings

        // If the Mac locks while the idle overlay is up, close it so it isn't waiting after unlock.
        lockObserver = DistributedNotificationCenter.default().addObserver(
            forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.artMode.hideIfIdle() }
        }

        loop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                self?.check()
            }
        }
    }

    private func check() {
        let minutes = settings.idleMinutes
        guard minutes > 0,
              spotify.snapshot?.state == .playing,
              !artMode.isShowing,
              SessionState.secondsSinceInput() >= Double(minutes * 60),
              !SessionState.isScreenLocked,
              !SessionState.displayIsAsleep,
              !SessionState.otherAppKeepsDisplayAwake()
        else { return }
        Self.log.notice("idle for \(minutes, privacy: .public) min while playing → idle art mode")
        artMode.show(mode: .idle)
    }
}
