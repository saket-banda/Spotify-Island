import Foundation

// Foundation-only (no SwiftUI/AppKit) so the model and parsers can be tested standalone.

/// The smallest timed unit: a word, or a syllable when the source splits words ("e" + "nough").
struct LyricSyllable: Equatable, Sendable {
    var text: String        // no surrounding spaces
    var start: Double       // seconds
    var end: Double
}

/// Syllables up to the next space. Rendered as one unit so wrapped lines break between words.
struct LyricWord: Equatable, Sendable {
    var syllables: [LyricSyllable]
    var start: Double { syllables.first?.start ?? 0 }
    var end: Double { syllables.last?.end ?? 0 }
    var text: String { syllables.map(\.text).joined() }
}

struct LyricLine: Equatable, Sendable {
    var start: Double
    var end: Double
    var words: [LyricWord]

    var text: String { words.map(\.text).joined(separator: " ") }
    /// An empty line: an instrumental gap, shown as ♪.
    var isBreak: Bool { words.isEmpty }
}

struct Lyrics: Equatable, Sendable {
    var lines: [LyricLine]
    /// True when word timings came from the source; false when they were estimated.
    var hasRealWordTiming: Bool

    /// Index of the line being sung at `time` (the last line that has started), or -1 before the first.
    func lineIndex(at time: Double) -> Int {
        var lo = 0, hi = lines.count - 1, found = -1
        while lo <= hi {
            let mid = (lo + hi) / 2
            if lines[mid].start <= time { found = mid; lo = mid + 1 } else { hi = mid - 1 }
        }
        return found
    }
}

// MARK: - Building lines

extension LyricLine {
    /// A timed piece as it comes from the source. Its text may carry a trailing space that marks a word end.
    struct Piece {
        var text: String
        var start: Double?
        var end: Double?
    }

    /// Build a line from timed pieces. A piece ending in whitespace ends a word;
    /// otherwise the next piece continues the same word (a syllable).
    /// Missing piece times are filled from neighbours and the line's own span.
    static func fromPieces(_ pieces: [Piece], lineStart: Double, lineEnd: Double) -> LyricLine {
        var words: [LyricWord] = []
        var current: [LyricSyllable] = []
        let usable = pieces.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        for (i, p) in usable.enumerated() {
            let start = p.start ?? (i == 0 ? lineStart : (usable[i - 1].end ?? usable[i - 1].start ?? lineStart))
            let end = p.end ?? (i + 1 < usable.count ? (usable[i + 1].start ?? lineEnd) : lineEnd)
            let trimmed = p.text.trimmingCharacters(in: .whitespacesAndNewlines)
            // Leading space means this piece starts a new word.
            if p.text.first?.isWhitespace == true, !current.isEmpty {
                words.append(LyricWord(syllables: current)); current = []
            }
            // A piece may itself hold several words ("go away") — split them, sharing its time.
            let parts = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
            if parts.count > 1 {
                let estimated = estimatedSyllables(parts, start: start, end: max(end, start))
                for (k, syl) in estimated.enumerated() {
                    current.append(syl)
                    if k < estimated.count - 1 { words.append(LyricWord(syllables: current)); current = [] }
                }
            } else {
                current.append(LyricSyllable(text: trimmed, start: start, end: max(end, start)))
            }
            if p.text.last?.isWhitespace == true {
                words.append(LyricWord(syllables: current)); current = []
            }
        }
        if !current.isEmpty { words.append(LyricWord(syllables: current)) }
        return LyricLine(start: lineStart, end: max(lineEnd, lineStart), words: words)
    }

    /// Build a line from text with only line-level timing, estimating each word's timing.
    ///
    /// Singing usually ends before the next line starts (pauses, instrumental bits), so words are
    /// spread over an estimated singing duration (0.10s per letter + 0.3s, capped by the line's
    /// span) rather than the whole gap. Each word gets time in proportion to its letters (+1).
    /// Tuned against LRCLIB's real word timings: mean word-start error 0.45s (whole-gap spread: 0.60s).
    static func estimated(text: String, start: Double, end: Double) -> LyricLine {
        let parts = text.split(whereSeparator: \.isWhitespace).map(String.init)
        let syllables = estimatedSyllables(parts, start: start, end: end)
        return LyricLine(start: start, end: max(end, start),
                         words: syllables.map { LyricWord(syllables: [$0]) })
    }

    static func estimatedSyllables(_ parts: [String], start: Double, end: Double) -> [LyricSyllable] {
        guard !parts.isEmpty else { return [] }
        let letters = parts.reduce(0) { $0 + $1.count }
        let span = max(end - start, 0.3)
        let singing = min(span, max(0.8, Double(letters) * 0.10 + 0.3))
        let weights = parts.map { Double($0.count + 1) }
        let total = weights.reduce(0, +)
        var t = start
        return zip(parts, weights).map { word, w in
            let d = singing * w / total
            defer { t += d }
            return LyricSyllable(text: word, start: t, end: t + d)
        }
    }
}

// MARK: - Parsers

/// LRCLIB's `lyricsfile`: a small YAML document with lines and (optionally) word timings:
///
///     lines:
///     - text: "I been tryna call "
///       start_ms: 27395
///       end_ms: 28960
///       words:
///       - text: "I "
///         start_ms: 27395
///         end_ms: 27549
///
/// Foundation has no YAML parser, so this reads exactly this shape. Unknown keys are ignored;
/// both compact (`  - text`) and indented (`    - text`) word lists are accepted.
enum LyricsfileParser {
    private struct PendingLine {
        var text = ""
        var start: Double?
        var end: Double?
        var pieces: [LyricLine.Piece] = []
    }

    static func parse(_ yaml: String) -> Lyrics? {
        var pending: [PendingLine] = []
        var line: PendingLine?
        var piece: LyricLine.Piece?
        var inLines = false

        func flushPiece() { if let p = piece { line?.pieces.append(p) }; piece = nil }
        func flushLine() { flushPiece(); if let l = line { pending.append(l) }; line = nil }

        for raw in yaml.split(separator: "\n", omittingEmptySubsequences: false) {
            let text = String(raw).replacingOccurrences(of: "\r", with: "")
            let stripped = text.trimmingCharacters(in: .whitespaces)
            if stripped.isEmpty || stripped.hasPrefix("#") { continue }

            let indent = text.prefix { $0 == " " }.count
            var body = Substring(text.dropFirst(indent))
            let dash = body.hasPrefix("- ")
            if dash { body = body.dropFirst(2) }
            guard let colon = body.firstIndex(of: ":") else { continue }
            let key = String(body[..<colon]).trimmingCharacters(in: .whitespaces)
            let value = decodeScalar(String(body[body.index(after: colon)...]).trimmingCharacters(in: .whitespaces))

            if indent == 0 && !dash {                     // top-level key: version / metadata / lines
                if inLines { flushLine() }
                inLines = (key == "lines")
                continue
            }
            guard inLines else { continue }

            if indent == 0 && dash {                      // "- text: …" starts a line
                flushLine()
                line = PendingLine()
                apply(key, value, toLine: &line)
            } else if indent == 2 && !dash {              // line field
                if key != "words" { flushPiece(); apply(key, value, toLine: &line) }
            } else if dash {                              // "  - text: …" starts a word/syllable
                flushPiece()
                piece = LyricLine.Piece(text: "")
                apply(key, value, toPiece: &piece)
            } else {                                      // word field
                apply(key, value, toPiece: &piece)
            }
        }
        flushLine()

        var lines: [LyricLine] = []
        var anyWords = false
        for (i, p) in pending.enumerated() {
            guard let start = p.start else { continue }
            let nextStart = pending[(i + 1)...].first(where: { $0.start != nil })?.start
            let end = p.end ?? nextStart ?? start + 5
            if p.pieces.contains(where: { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }) {
                anyWords = true
                lines.append(.fromPieces(p.pieces, lineStart: start, lineEnd: end))
            } else {
                lines.append(.estimated(text: p.text, start: start, end: end))
            }
        }
        lines.sort { $0.start < $1.start }
        guard lines.contains(where: { !$0.isBreak }) else { return nil }
        return Lyrics(lines: lines, hasRealWordTiming: anyWords)
    }

    private static func apply(_ key: String, _ value: String, toLine line: inout PendingLine?) {
        switch key {
        case "text": line?.text = value
        case "start_ms": line?.start = Double(value).map { $0 / 1000 }
        case "end_ms": line?.end = Double(value).map { $0 / 1000 }
        default: break
        }
    }

    private static func apply(_ key: String, _ value: String, toPiece piece: inout LyricLine.Piece?) {
        switch key {
        case "text": piece?.text = value
        case "start_ms": piece?.start = Double(value).map { $0 / 1000 }
        case "end_ms": piece?.end = Double(value).map { $0 / 1000 }
        default: break
        }
    }

    /// YAML scalar: "double-quoted" with escapes, 'single-quoted' with '' for ', or plain.
    static func decodeScalar(_ s: String) -> String {
        if s.count >= 2, s.hasPrefix("\""), s.hasSuffix("\"") {
            return unescapeDoubleQuoted(String(s.dropFirst().dropLast()))
        }
        if s.count >= 2, s.hasPrefix("'"), s.hasSuffix("'") {
            return String(s.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
        }
        if s == "~" || s == "null" { return "" }
        return s
    }

    private static func unescapeDoubleQuoted(_ s: String) -> String {
        var out = ""
        var it = s.makeIterator()
        while let c = it.next() {
            guard c == "\\", let e = it.next() else { out.append(c); continue }
            switch e {
            case "n": out.append("\n")
            case "t": out.append("\t")
            case "r": out.append("\r")
            case "0": out.append("\0")
            case " ": out.append(" ")
            case "_": out.append("\u{00A0}")
            case "\"", "\\", "/": out.append(e)
            case "x", "u", "U":
                let n = e == "x" ? 2 : e == "u" ? 4 : 8
                var hex = ""
                for _ in 0..<n { if let h = it.next() { hex.append(h) } }
                if let v = UInt32(hex, radix: 16), let scalar = Unicode.Scalar(v) { out.unicodeScalars.append(scalar) }
            default: out.append("\\"); out.append(e)
            }
        }
        return out
    }
}

/// Classic LRC (`syncedLyrics`): `[mm:ss.xx]text`, several stamps per line allowed,
/// an optional `[offset:±ms]` tag, and optional enhanced word tags `<mm:ss.xx>word`.
enum LRCParser {
    static func parse(_ lrc: String, duration: Double?) -> Lyrics? {
        var offset = 0.0
        var entries: [(time: Double, text: String)] = []
        for raw in lrc.components(separatedBy: .newlines) {
            var rest = Substring(raw)
            var times: [Double] = []
            while rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
                let tag = rest[rest.index(after: rest.startIndex)..<close]
                if let t = timestamp(tag) {
                    times.append(t)
                } else if tag.lowercased().hasPrefix("offset:") {
                    offset = Double(tag.dropFirst(7).trimmingCharacters(in: .whitespaces)) ?? 0
                }
                rest = rest[rest.index(after: close)...]
            }
            // Positive offset = lyrics should appear earlier.
            for t in times { entries.append((max(0, t - offset / 1000), String(rest))) }
        }
        entries.sort { $0.time < $1.time }

        var lines: [LyricLine] = []
        var anyWords = false
        for (i, e) in entries.enumerated() {
            let end = i + 1 < entries.count ? entries[i + 1].time : (duration.map { max($0, e.time) } ?? e.time + 5)
            if e.text.contains("<"), let pieces = enhancedPieces(e.text), !pieces.isEmpty {
                anyWords = true
                lines.append(.fromPieces(pieces, lineStart: e.time, lineEnd: end))
            } else {
                lines.append(.estimated(text: e.text.trimmingCharacters(in: .whitespaces), start: e.time, end: end))
            }
        }
        guard lines.contains(where: { !$0.isBreak }) else { return nil }
        return Lyrics(lines: lines, hasRealWordTiming: anyWords)
    }

    /// "<00:12.00>I <00:12.50>been" → pieces with start times (end = next piece's start).
    private static func enhancedPieces(_ text: String) -> [LyricLine.Piece]? {
        var pieces: [LyricLine.Piece] = []
        var rest = Substring(text)
        var leading = ""
        while let open = rest.firstIndex(of: "<") {
            let before = String(rest[..<open])
            if pieces.isEmpty { leading += before } else { pieces[pieces.count - 1].text += before }
            guard let close = rest[open...].firstIndex(of: ">"),
                  let t = timestamp(rest[rest.index(after: open)..<close]) else { return nil }
            pieces.append(LyricLine.Piece(text: "", start: t, end: nil))
            rest = rest[rest.index(after: close)...]
        }
        guard !pieces.isEmpty else { return nil }
        pieces[pieces.count - 1].text += rest
        if !leading.trimmingCharacters(in: .whitespaces).isEmpty { pieces[0].text = leading + pieces[0].text }
        // A piece's end is the next piece's start.
        for i in pieces.indices.dropLast() { pieces[i].end = pieces[i + 1].start }
        return pieces
    }

    /// "mm:ss.xx", "mm:ss.xxx", "mm:ss:xx" or "mm:ss" → seconds.
    static func timestamp(_ s: Substring) -> Double? {
        let parts = s.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2 || parts.count == 3,
              let minutes = Double(parts[0].trimmingCharacters(in: .whitespaces)),
              minutes >= 0 else { return nil }
        var seconds: Double?
        if parts.count == 2 {
            seconds = Double(parts[1].trimmingCharacters(in: .whitespaces))
        } else if let sec = Double(parts[1]), let frac = Double("0." + parts[2]) {
            seconds = sec + frac
        }
        guard let seconds, seconds >= 0 else { return nil }
        return minutes * 60 + seconds
    }
}
