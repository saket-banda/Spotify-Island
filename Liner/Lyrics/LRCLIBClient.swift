import Foundation
import os

/// One LRCLIB record (`/api/get` returns one, `/api/search` an array of them).
struct LRCLIBRecord: Codable, Sendable {
    var id: Int?
    var trackName: String?
    var artistName: String?
    var albumName: String?
    var duration: Double?
    var instrumental: Bool?
    var plainLyrics: String?
    var syncedLyrics: String?
    /// YAML with line (and, when `hasWordSync`, word) timings. See LyricsfileParser.
    var lyricsfile: String?
    var hasWordSync: Bool?
}

/// Fetches lyrics from LRCLIB (free, no key) with an on-disk cache per Spotify track ID.
/// Only the track title, artist, album and duration are sent, with User-Agent "Liner/1.0".
actor LRCLIBClient {
    static let shared = LRCLIBClient()

    private let session: URLSession
    private let cacheDir: URL
    private static let log = Logger(subsystem: "app.liner.Liner", category: "lyrics")
    /// Re-check "not found" after this long; found lyrics are kept indefinitely.
    private let notFoundTTL: TimeInterval = 3 * 24 * 3600

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 10
        config.httpAdditionalHeaders = ["User-Agent": "Liner/1.0"]
        session = URLSession(configuration: config)
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        cacheDir = caches.appendingPathComponent("app.liner.Liner/lyrics", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
    }

    /// The best record for a track, or nil if LRCLIB has none. Throws on network/server errors
    /// (those aren't cached, so the next play retries).
    func lookup(_ track: Track) async throws -> LRCLIBRecord? {
        if let cached = readCache(track.id) {
            Self.log.debug("cache hit")
            return cached.record
        }
        let duration = Int(track.duration.rounded())
        var record = try await get(name: track.name, artist: track.artist, album: track.album, duration: duration)
        if record == nil {
            record = try await search(name: Self.cleanTitle(track.name), artist: Self.firstArtist(track.artist),
                                      duration: track.duration)
        }
        writeCache(track.id, CacheEntry(fetchedAt: .now, record: record))
        Self.log.notice("lyrics fetched: \(record == nil ? "not found" : (record?.hasWordSync == true ? "word sync" : "line sync"), privacy: .public)")
        return record
    }

    // MARK: - API

    private func get(name: String, artist: String, album: String, duration: Int) async throws -> LRCLIBRecord? {
        var c = URLComponents(string: "https://lrclib.net/api/get")!
        c.queryItems = [
            .init(name: "track_name", value: name),
            .init(name: "artist_name", value: artist),
            .init(name: "album_name", value: album),
            .init(name: "duration", value: String(duration)),
        ]
        let (data, response) = try await session.data(from: c.url!)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: return try JSONDecoder().decode(LRCLIBRecord.self, from: data)
        case 404: return nil
        case let code: throw URLError(.badServerResponse, userInfo: ["status": code ?? -1])
        }
    }

    /// Fallback when the exact lookup misses: search by title + artist and take the closest
    /// duration (±3s), preferring word sync, then line sync.
    private func search(name: String, artist: String, duration: Double) async throws -> LRCLIBRecord? {
        var c = URLComponents(string: "https://lrclib.net/api/search")!
        c.queryItems = [.init(name: "track_name", value: name), .init(name: "artist_name", value: artist)]
        let (data, response) = try await session.data(from: c.url!)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        let results = try JSONDecoder().decode([LRCLIBRecord].self, from: data)
        func rank(_ r: LRCLIBRecord) -> Int {
            (r.hasWordSync == true ? 2 : 0) + (r.syncedLyrics?.isEmpty == false || r.lyricsfile?.isEmpty == false ? 1 : 0)
        }
        return results
            .filter { abs(($0.duration ?? -100) - duration) <= 3 }
            .max { (rank($0), -abs(($0.duration ?? 0) - duration)) < (rank($1), -abs(($1.duration ?? 0) - duration)) }
    }

    /// "Song - Remastered 2011" / "Song (feat. X)" → "Song"
    static func cleanTitle(_ s: String) -> String {
        var t = s
        if let r = t.range(of: " - ") { t = String(t[..<r.lowerBound]) }
        if let r = t.range(of: #"\s*[\(\[](feat\.|ft\.|with )[^\)\]]*[\)\]]"#, options: [.regularExpression, .caseInsensitive]) {
            t.removeSubrange(r)
        }
        return t.trimmingCharacters(in: .whitespaces)
    }

    /// "Artist A, Artist B" → "Artist A"
    static func firstArtist(_ s: String) -> String {
        s.components(separatedBy: ", ").first ?? s
    }

    // MARK: - Cache

    private struct CacheEntry: Codable {
        var fetchedAt: Date
        var record: LRCLIBRecord?     // nil = LRCLIB has nothing for this track
    }

    private func cacheURL(_ trackID: String) -> URL {
        let safe = trackID.map { $0.isLetter || $0.isNumber ? $0 : "_" }
        return cacheDir.appendingPathComponent(String(safe) + ".json")
    }

    private func readCache(_ trackID: String) -> CacheEntry? {
        guard let data = try? Data(contentsOf: cacheURL(trackID)),
              let entry = try? JSONDecoder().decode(CacheEntry.self, from: data) else { return nil }
        if entry.record == nil, Date.now.timeIntervalSince(entry.fetchedAt) > notFoundTTL { return nil }
        return entry
    }

    private func writeCache(_ trackID: String, _ entry: CacheEntry) {
        guard let data = try? JSONEncoder().encode(entry) else { return }
        try? data.write(to: cacheURL(trackID), options: .atomic)
    }
}
