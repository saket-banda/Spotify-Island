import AppKit
import CoreText
import SwiftUI

/// Date line, a big clock whose digits are real Liquid Glass, and the status row under it
/// (reference/02, 03). Shared by art mode, idle mode and the lock screen.
struct ClockHeader: View {
    let palette: ArtPalette
    /// Screen height; everything scales from it.
    let height: CGFloat

    var body: some View {
        TimelineView(.everyMinute) { ctx in
            VStack(spacing: height * 0.004) {
                Text(Self.dateString(ctx.date))
                    .font(.system(size: height * 0.026, weight: .semibold, design: .serif))
                    .foregroundStyle(palette.text)
                    .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
                GlassClockText(text: Self.timeString(ctx.date), fontSize: height * 0.15, tint: palette.accent)
                StatusRow(palette: palette, fontSize: height * 0.019)
                    .padding(.top, height * 0.008)
            }
        }
    }

    /// "9:54", following the user's 12/24-hour setting, with no AM/PM.
    static func timeString(_ date: Date) -> String {
        date.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute(.twoDigits))
    }

    /// "Thu Oct 29"
    static func dateString(_ date: Date) -> String {
        dateFormatter.string(from: date)
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = .current
        f.dateFormat = "EEE MMM d"
        return f
    }()
}

/// Text rendered as Liquid Glass shaped like its own glyphs, so the glass refracts
/// whatever is behind it (the blurred album art).
struct GlassClockText: View {
    let text: String
    let fontSize: CGFloat
    let tint: Color

    var body: some View {
        let shape = GlyphShape(text: text, fontSize: fontSize)
        let size = GlyphShape.bounds(text: text, fontSize: fontSize).size
        ZStack {
            shape.fill(tint.opacity(0.16))                                   // body color
            Color.clear.glassEffect(.clear.tint(tint.opacity(0.3)), in: shape) // the glass
            shape.stroke(                                                     // rim highlight
                LinearGradient(colors: [.white.opacity(0.8), .white.opacity(0.06)],
                               startPoint: .top, endPoint: .bottom),
                lineWidth: max(1, fontSize * 0.008)
            )
        }
        .frame(width: size.width, height: size.height)
        .shadow(color: .black.opacity(0.22), radius: fontSize * 0.12, y: fontSize * 0.05)
        .accessibilityElement()
        .accessibilityLabel(text)
    }
}

/// The outline of a string's glyphs as a SwiftUI Shape (CoreText → CGPath).
struct GlyphShape: Shape {
    let text: String
    let fontSize: CGFloat

    /// A heavy serif face (New York) for the clock digits.
    static func font(size: CGFloat) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: .heavy)
        if let serif = base.fontDescriptor.withDesign(.serif), let f = NSFont(descriptor: serif, size: size) {
            return f
        }
        return base
    }

    /// Glyph outlines in CoreText's y-up space, at their natural size.
    static func rawPath(text: String, fontSize: CGFloat) -> CGPath {
        let font = font(size: fontSize) as CTFont
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(string: text, attributes: [.font: font as NSFont]))
        let path = CGMutablePath()
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            let count = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
            for i in 0..<count {
                if let glyphPath = CTFontCreatePathForGlyph(font, glyphs[i], nil) {
                    path.addPath(glyphPath,
                                 transform: CGAffineTransform(translationX: positions[i].x, y: positions[i].y))
                }
            }
        }
        return path
    }

    static func bounds(text: String, fontSize: CGFloat) -> CGRect {
        rawPath(text: text, fontSize: fontSize).boundingBoxOfPath
    }

    func path(in rect: CGRect) -> Path {
        let raw = Self.rawPath(text: text, fontSize: fontSize)
        let b = raw.boundingBoxOfPath
        guard b.width > 0, b.height > 0 else { return Path() }
        // Fit into rect and flip y (CoreText is y-up, SwiftUI is y-down).
        let scale = min(rect.width / b.width, rect.height / b.height)
        var t = CGAffineTransform.identity
            .translatedBy(x: rect.midX, y: rect.midY)
            .scaledBy(x: scale, y: -scale)
            .translatedBy(x: -b.midX, y: -b.midY)
        return Path(raw.copy(using: &t) ?? raw)
    }
}
