import AppKit
import SwiftUI

/// Colors pulled from the album art. They drive art mode's backdrop tint, the clock's
/// glass tint and the date text color.
struct ArtPalette: Equatable {
    /// Deep, darkened average color, used behind the blurred art.
    var background: Color
    /// The art's most vibrant color, used to tint the glass clock.
    var accent: Color
    /// A light, mostly desaturated version of the accent: readable text on the art.
    var text: Color

    static let fallback = ArtPalette(background: Color(white: 0.07),
                                     accent: Color(white: 0.85),
                                     text: Color(white: 0.96))

    /// Downsample to 24×24, then take the average color (background) and the mean of the
    /// top 10% most vibrant pixels (accent). Cheap enough to run on the main thread.
    static func from(_ image: NSImage) -> ArtPalette {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let srgb = CGColorSpace(name: CGColorSpace.sRGB) else { return .fallback }
        let side = 24
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: side, height: side,
                                      bitsPerComponent: 8, bytesPerRow: side * 4, space: srgb,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return .fallback }

        var sum = (r: 0.0, g: 0.0, b: 0.0)
        var samples: [(score: Double, h: Double, s: Double, v: Double)] = []
        samples.reserveCapacity(side * side)
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Double(pixels[i]) / 255, g = Double(pixels[i + 1]) / 255, b = Double(pixels[i + 2]) / 255
            sum.r += r; sum.g += g; sum.b += b
            let (h, s, v) = hsv(r, g, b)
            // Vibrant = saturated and reasonably bright; heavily discount near-black pixels.
            samples.append((s * v * (v > 0.25 ? 1 : 0.2), h, s, v))
        }
        let n = Double(side * side)
        let avg = hsv(sum.r / n, sum.g / n, sum.b / n)
        let background = Color(hue: avg.h,
                               saturation: min(avg.s * 1.1, 0.85),
                               brightness: min(avg.v, 0.5) * 0.55)

        // Mean of the most vibrant tenth. Hue is averaged on the circle so reds don't split.
        let top = samples.sorted { $0.score > $1.score }.prefix(max(1, samples.count / 10))
        var x = 0.0, y = 0.0, s = 0.0, v = 0.0
        for p in top {
            x += cos(p.h * 2 * .pi); y += sin(p.h * 2 * .pi)
            s += p.s; v += p.v
        }
        let k = Double(top.count)
        var hue = atan2(y, x) / (2 * .pi)
        if hue < 0 { hue += 1 }
        s /= k; v /= k

        if s < 0.12 {
            // Black-and-white art: keep it neutral.
            return ArtPalette(background: background, accent: Color(white: 0.9), text: Color(white: 0.96))
        }
        return ArtPalette(
            background: background,
            accent: Color(hue: hue, saturation: min(s, 0.75), brightness: max(v, 0.8)),
            text: Color(hue: hue, saturation: min(s * 0.35, 0.3), brightness: 0.96)
        )
    }

    private static func hsv(_ r: Double, _ g: Double, _ b: Double) -> (h: Double, s: Double, v: Double) {
        let maxC = max(r, g, b), minC = min(r, g, b), delta = maxC - minC
        var h = 0.0
        if delta > 0 {
            if maxC == r { h = ((g - b) / delta).truncatingRemainder(dividingBy: 6) }
            else if maxC == g { h = (b - r) / delta + 2 }
            else { h = (r - g) / delta + 4 }
            h /= 6
            if h < 0 { h += 1 }
        }
        return (h, maxC == 0 ? 0 : delta / maxC, maxC)
    }
}
