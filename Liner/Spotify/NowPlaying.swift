import Foundation

enum PlayerState: String {
    case playing, paused, stopped
}

struct Track: Equatable {
    var id: String
    var name: String
    var artist: String
    var album: String
    var duration: Double        // seconds
    var artworkURL: URL?
}

/// One reading of Spotify's state. Position is sampled at `sampledAt`; use
/// `position(at:)` to get a smoothly advancing value between polls.
struct PlaybackSnapshot: Equatable {
    var state: PlayerState
    var track: Track?
    var position: Double        // seconds, at `sampledAt`
    var sampledAt: Date
    var shuffling: Bool
    var repeating: Bool
    var volume: Int

    func position(at date: Date) -> Double {
        guard state == .playing else { return position }
        let p = position + date.timeIntervalSince(sampledAt)
        if let d = track?.duration, d > 0 { return min(p, d) }
        return p
    }
}

enum SpotifyStatus: Equatable {
    case notRunning
    case notInstalled
    /// Spotify is running but hasn't answered yet (launching, or the permission prompt is open).
    case connecting
    case notAuthorized
    case error(String)
    case connected(PlaybackSnapshot)
}

extension Double {
    /// 125.3 -> "2:05"
    var mmss: String {
        guard isFinite, self >= 0 else { return "0:00" }
        let s = Int(self)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
