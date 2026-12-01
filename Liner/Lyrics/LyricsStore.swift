import Foundation
import Observation
import os

/// Lyrics for the current track. Loaded when the track changes (SpotifyController calls `load`),
/// so they're usually ready before art mode opens. Does nothing while lyrics are turned off.
@MainActor
@Observable
final class LyricsStore {
    enum State: Equatable {
        case idle            // lyrics off, nothing playing, or not a song (ad/podcast)
        case loading
        case synced(Lyrics)
        case unsynced        // LRCLIB only has plain text; art mode shows nothing
        case instrumental
        case notFound
        case failed          // network/server error; retried next time the track plays
    }

    private(set) var state: State = .idle {
        didSet {
            guard state != oldValue else { return }
            let summary: String = switch state {
            case .idle: "idle"
            case .loading: "loading"
            case .synced(let l): "synced lines=\(l.lines.count) realWordTiming=\(l.hasRealWordTiming)"
            case .unsynced: "unsynced (plain only)"
            case .instrumental: "instrumental"
            case .notFound: "not found"
            case .failed: "failed"
            }
            Self.log.notice("lyrics → \(summary, privacy: .public)")
        }
    }

    private static let log = Logger(subsystem: "app.liner.Liner", category: "lyrics")

    var lyrics: Lyrics? {
        if case .synced(let l) = state { return l }
        return nil
    }

    @ObservationIgnored private var trackID: String?
    @ObservationIgnored private var task: Task<Void, Never>?

    func load(_ track: Track?) {
        guard track?.id != trackID else { return }
        trackID = track?.id
        task?.cancel()
        guard AppSettings.shared.showLyrics, let track, Self.isSong(track) else {
            state = .idle
            return
        }
        state = .loading
        task = Task {
            let result: State
            do {
                result = Self.state(from: try await LRCLIBClient.shared.lookup(track), duration: track.duration)
            } catch {
                result = .failed
            }
            guard !Task.isCancelled, trackID == track.id else { return }
            state = result
        }
    }

    /// Force a fresh load of `track` (e.g. after lyrics were turned back on).
    func reload(_ track: Track?) {
        trackID = nil
        load(track)
    }

    private static func isSong(_ track: Track) -> Bool {
        !track.id.hasPrefix("spotify:ad:") && !track.id.hasPrefix("spotify:episode:") && !track.name.isEmpty
    }

    /// Prefer `lyricsfile` (word timing, or accurate line ends), then LRC `syncedLyrics`.
    nonisolated static func state(from record: LRCLIBRecord?, duration: Double) -> State {
        guard let record else { return .notFound }
        if record.instrumental == true { return .instrumental }
        if let lf = record.lyricsfile, let l = LyricsfileParser.parse(lf) { return .synced(l) }
        if let lrc = record.syncedLyrics, let l = LRCParser.parse(lrc, duration: duration) { return .synced(l) }
        if record.plainLyrics?.isEmpty == false { return .unsynced }
        return .notFound
    }
}
