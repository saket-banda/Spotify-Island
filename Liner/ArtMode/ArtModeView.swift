import SwiftUI

/// Full-screen art mode (reference/02-art-mode-lockscreen-TARGET.webp):
/// blurred enlarged art as the backdrop, date + glass clock on top,
/// the sharp cover in the middle and a glass mini player below.
struct ArtModeView: View {
    let spotify: SpotifyController
    let onClose: () -> Void

    var body: some View {
        let palette = spotify.artwork.palette
        let image = spotify.artwork.image
        // Lyrics column only when the setting is on and LRCLIB had synced lyrics.
        let lyrics = AppSettings.shared.showLyrics ? spotify.lyrics.lyrics : nil
        GeometryReader { geo in
            let h = geo.size.height
            let coverSide = min(h * 0.36, geo.size.width * 0.4, 460)
            ZStack {
                ArtBackdrop(image: image, palette: palette)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onClose)       // click the background to close

                VStack(spacing: 0) {
                    ClockHeader(palette: palette, height: h)
                    Spacer().frame(height: h * 0.03)
                    // Cover + player; with lyrics, they move left and lyrics fill the right.
                    HStack(alignment: .center, spacing: lyrics == nil ? 0 : geo.size.width * 0.05) {
                        VStack(spacing: 0) {
                            ArtworkView(image: image, cornerRadius: coverSide * 0.035)
                                .frame(width: coverSide, height: coverSide)
                                .shadow(color: .black.opacity(0.45), radius: 32, y: 18)
                                .id(image)                 // crossfade on track change
                                .transition(.opacity)
                            Spacer().frame(height: h * 0.035)
                            if let snap = spotify.snapshot, let track = snap.track {
                                ArtMiniPlayer(spotify: spotify, snapshot: snap, track: track, palette: palette)
                            } else {
                                Text("Nothing playing")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(palette.text.opacity(0.7))
                            }
                        }
                        if let lyrics, let snap = spotify.snapshot {
                            LyricsView(lyrics: lyrics, snapshot: snap, palette: palette, fontSize: h * 0.034)
                                .frame(width: min(geo.size.width * 0.38, 640),
                                       height: coverSide + h * 0.035 + 140)
                                .transition(.opacity.combined(with: .move(edge: .trailing)))
                        }
                    }
                    .animation(.spring(response: 0.6, dampingFraction: 0.9), value: lyrics != nil)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .animation(.easeInOut(duration: 0.6), value: image)
            }
        }
        .ignoresSafeArea()                 // fill under the notch / menu bar area
        .environment(\.colorScheme, .dark)
    }
}

/// The album art scaled up and heavily blurred, tinted by the palette and darkened
/// slightly towards the bottom so the player stays readable.
struct ArtBackdrop: View {
    let image: NSImage?
    let palette: ArtPalette

    var body: some View {
        ZStack {
            palette.background
            if let image {
                // Color.clear takes the screen size; the fill image is clipped to it.
                Color.clear
                    .overlay {
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .scaleEffect(1.3)
                            .blur(radius: 80, opaque: true)
                            .saturation(1.15)
                    }
                    .clipped()
                    .id(image)
                    .transition(.opacity)
            }
            palette.background.opacity(0.25)
            LinearGradient(colors: [.black.opacity(0.1), .black.opacity(0.45)],
                           startPoint: .top, endPoint: .bottom)
        }
        .animation(.easeInOut(duration: 0.8), value: image)
    }
}

/// Compact glass player under the cover: centered title/artist, progress, controls.
struct ArtMiniPlayer: View {
    let spotify: SpotifyController
    let snapshot: PlaybackSnapshot
    let track: Track
    let palette: ArtPalette

    var body: some View {
        VStack(spacing: 10) {
            VStack(spacing: 2) {
                Text(track.name)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                Text(track.artist)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
            }
            ProgressRow(snapshot: snapshot, track: track) { spotify.seek(to: $0) }
            PlayerControls(spotify: spotify, snapshot: snapshot, size: .compact)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .frame(width: 320)
        .glassEffect(.regular.tint(palette.background.opacity(0.35)),
                     in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    }
}
