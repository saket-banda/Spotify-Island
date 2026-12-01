import AppKit
import Observation

/// Loads the current track's cover from Spotify's artwork URL (i.scdn.co).
/// Keeps a small in-memory cache so skipping back and forth doesn't refetch.
@MainActor
@Observable
final class ArtworkLoader {
    private(set) var image: NSImage? {
        didSet { if image !== oldValue { palette = image.map(ArtPalette.from) ?? .fallback } }
    }

    /// Colors from the current cover (fallback grays when there's no cover).
    private(set) var palette: ArtPalette = .fallback

    @ObservationIgnored private var url: URL?
    @ObservationIgnored private var cache: [URL: NSImage] = [:]
    @ObservationIgnored private var cacheOrder: [URL] = []
    @ObservationIgnored private var task: Task<Void, Never>?

    func load(_ newURL: URL?) {
        guard newURL != url else { return }
        url = newURL
        task?.cancel()
        guard let newURL else { image = nil; return }
        if let hit = cache[newURL] { image = hit; return }

        // Keep showing the previous cover until the new one arrives (avoids a flash).
        task = Task {
            do {
                let (data, response) = try await URLSession.shared.data(from: newURL)
                guard !Task.isCancelled else { return }
                guard (response as? HTTPURLResponse)?.statusCode == 200, let img = NSImage(data: data) else {
                    if url == newURL { image = nil }
                    return
                }
                remember(img, for: newURL)
                if url == newURL { image = img }
            } catch {
                if !Task.isCancelled, url == newURL { image = nil }
            }
        }
    }

    private func remember(_ img: NSImage, for key: URL) {
        cache[key] = img
        cacheOrder.append(key)
        if cacheOrder.count > 20 { cache[cacheOrder.removeFirst()] = nil }
    }
}
