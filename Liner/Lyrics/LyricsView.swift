import SwiftUI

/// Art mode's lyrics column. Shows the previous line, the current line (lit word by word, with
/// a soft karaoke fill sweeping across each word or syllable) and the next few lines.
struct LyricsView: View {
    let lyrics: Lyrics
    let snapshot: PlaybackSnapshot
    let palette: ArtPalette
    /// Font size of the current line; other lines are smaller.
    let fontSize: CGFloat

    /// Light words up slightly early: Spotify's reported position trails what you hear a little.
    static let lead: Double = 0.15

    var body: some View {
        // 30 fps while playing for a smooth fill; frozen while paused.
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: snapshot.state != .playing)) { ctx in
            let time = snapshot.position(at: ctx.date) + Self.lead
            let current = lyrics.lineIndex(at: time)
            let first = max(0, current - 1)
            let last = min(lyrics.lines.count - 1, max(current, 0) + 3)

            VStack(alignment: .leading, spacing: fontSize * 0.6) {
                ForEach(first...last, id: \.self) { i in
                    LyricLineView(line: lyrics.lines[i],
                                  role: i < current ? .past : (i == current ? .current : .upcoming),
                                  time: time, palette: palette, fontSize: fontSize)
                        .transition(.asymmetric(
                            insertion: .opacity.combined(with: .offset(y: fontSize)),
                            removal: .opacity.combined(with: .offset(y: -fontSize))))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .animation(.spring(response: 0.55, dampingFraction: 0.85), value: current)
        }
        .accessibilityElement(children: .combine)
    }
}

struct LyricLineView: View {
    enum Role { case past, current, upcoming }

    let line: LyricLine
    let role: Role
    let time: Double
    let palette: ArtPalette
    let fontSize: CGFloat

    var body: some View {
        if line.isBreak {
            Text("♪")
                .font(.system(size: fontSize * (role == .current ? 1 : 0.8), weight: .bold))
                .foregroundStyle(palette.text.opacity(role == .current ? 0.85 : 0.3))
        } else if role == .current {
            let font = Font.system(size: fontSize, weight: .bold)
            FlowLayout(spacing: fontSize * 0.28, lineSpacing: fontSize * 0.15) {
                ForEach(line.words.indices, id: \.self) { w in
                    HStack(spacing: 0) {
                        ForEach(line.words[w].syllables.indices, id: \.self) { s in
                            let syl = line.words[w].syllables[s]
                            KaraokeText(text: syl.text, font: font,
                                        progress: Self.progress(syl, at: time), palette: palette)
                        }
                    }
                }
            }
        } else {
            Text(line.text)
                .font(.system(size: fontSize * 0.78, weight: .semibold))
                .foregroundStyle(palette.text.opacity(role == .past ? 0.28 : 0.45))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    static func progress(_ s: LyricSyllable, at time: Double) -> Double {
        min(max((time - s.start) / max(s.end - s.start, 0.05), 0), 1)
    }
}

/// Dim text with a bright copy masked from the left by `progress`, with a soft edge.
struct KaraokeText: View {
    let text: String
    let font: Font
    let progress: Double
    let palette: ArtPalette

    var body: some View {
        let edge = 0.12
        let solid = max(0, progress * (1 + edge) - edge)
        let fade = min(1, progress * (1 + edge))
        Text(text)
            .font(font)
            .foregroundStyle(palette.text.opacity(0.32))
            .overlay {
                Text(text)
                    .font(font)
                    .foregroundStyle(palette.text)
                    .shadow(color: palette.accent.opacity(0.45 * progress), radius: 12)
                    .mask {
                        LinearGradient(stops: [.init(color: .black, location: solid),
                                               .init(color: .clear, location: fade)],
                                       startPoint: .leading, endPoint: .trailing)
                    }
            }
    }
}

/// Lays children out left to right and wraps to a new row when the width runs out.
struct FlowLayout: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + lineSpacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for i in row.indices {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                                  proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width maxWidth: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for (i, view) in subviews.enumerated() {
            let size = view.sizeThatFits(.unspecified)
            let needed = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            if !row.indices.isEmpty && needed > maxWidth {
                rows.append(row)
                row = Row()
            }
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(i)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}
