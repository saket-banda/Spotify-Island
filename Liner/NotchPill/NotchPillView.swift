import SwiftUI
import Observation

@MainActor
@Observable
final class NotchPillModel {
    var isExpanded = false
    var geometry: NotchGeometry?
}

/// Collapsed: a black band around the notch, cover on the left ear, waveform on the right.
/// Expanded (on hover): grows down into the player card (reference/01 and 06).
struct NotchPillView: View {
    /// Height of the card area below the notch when expanded.
    static let cardHeight: CGFloat = 178

    let spotify: SpotifyController
    let model: NotchPillModel
    let onHover: (Bool) -> Void

    var body: some View {
        if let geo = model.geometry {
            pill(geo)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .ignoresSafeArea()       // the notch's safe area must not affect layout
                .environment(\.colorScheme, .dark)
        }
    }

    private func pill(_ geo: NotchGeometry) -> some View {
        let expanded = model.isExpanded
        let size = expanded ? geo.expandedSize : geo.collapsedSize
        let radius: CGFloat = expanded ? 28 : 10
        let shape = UnevenRoundedRectangle(bottomLeadingRadius: radius,
                                           bottomTrailingRadius: radius,
                                           style: .continuous)
        return ZStack(alignment: .top) {
            shape.fill(Color.black)
            if expanded {
                expandedContent(geo)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            } else {
                collapsedContent(geo)
                    .transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .contentShape(shape)
        .onHover(perform: onHover)
    }

    private func collapsedContent(_ geo: NotchGeometry) -> some View {
        HStack(spacing: 0) {
            ArtworkView(image: spotify.artwork.image, cornerRadius: 5)
                .frame(width: geo.barHeight - 10, height: geo.barHeight - 10)
                .frame(width: geo.earWidth)
            Spacer(minLength: geo.notchWidth)
            PlayingGlyph(isPlaying: spotify.snapshot?.state == .playing)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: geo.earWidth)
        }
        .frame(height: geo.barHeight)
    }

    private func expandedContent(_ geo: NotchGeometry) -> some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: geo.barHeight)     // the notch / menu bar strip
            if let snap = spotify.snapshot, let track = snap.track {
                PlayerCard(spotify: spotify, snapshot: snap, track: track)
                    .padding(.horizontal, 24)
                    .padding(.top, 10)
            }
            Spacer(minLength: 0)
        }
    }
}
