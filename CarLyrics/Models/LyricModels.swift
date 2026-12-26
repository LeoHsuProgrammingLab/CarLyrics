import Foundation

public enum LyricSource: String, Codable, CaseIterable, Sendable {
    case custom = "Custom"
    case lrclib = "LRCLIB"
    case netease = "NetEase"
    case qqMusic = "QQ Music"
    case demo = "Demo"
    case none = "No Lyrics"

    public var shortBadge: String {
        switch self {
        case .custom: return "Custom"
        case .lrclib: return "LRCLIB"
        case .netease: return "NetEase"
        case .qqMusic: return "QQ"
        case .demo: return "Demo"
        case .none: return "None"
        }
    }
}

public struct LyricLine: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String { "\(timeMs)-\(text)" }
    public var timeMs: Int
    public var text: String
    public var translation: String?

    public init(timeMs: Int, text: String, translation: String? = nil) {
        self.timeMs = max(0, timeMs)
        self.text = text
        self.translation = translation
    }
}

public enum LyricDisplayStyle: String, Codable, CaseIterable, Sendable {
    case moveUpScroll = "Move-Up Scroll"
    case ktvAlternating = "KTV Alternating"
    case singleLine = "Single Line"
}

public struct LyricDocument: Codable, Equatable, Sendable {
    public var trackKey: String
    public var trackTitle: String
    public var artistName: String
    public var source: LyricSource
    public var isSynced: Bool
    public var lines: [LyricLine]
    public var rawText: String
    /// User-adjustable timing offset in milliseconds (positive = show lyrics earlier).
    public var offsetMs: Int
    public var updatedAt: Date

    public init(
        trackKey: String,
        trackTitle: String,
        artistName: String,
        source: LyricSource,
        isSynced: Bool,
        lines: [LyricLine],
        rawText: String,
        offsetMs: Int = 0,
        updatedAt: Date = Date()
    ) {
        self.trackKey = trackKey
        self.trackTitle = trackTitle
        self.artistName = artistName
        self.source = source
        self.isSynced = isSynced
        self.lines = lines
        self.rawText = rawText
        self.offsetMs = offsetMs
        self.updatedAt = updatedAt
    }

    public struct ActiveLinePair: Equatable, Sendable {
        public let index: Int
        public let topLine: String
        public let bottomLine: String
        public let activeSlot: ActiveLyricSlot
        public let activeLineText: String
    }

    /// Computes the active CarPlay lyric lines for a given playback position and display style.
    public func activeLinePair(
        at playbackMs: Int,
        style: LyricDisplayStyle = .moveUpScroll
    ) -> ActiveLinePair {
        guard !lines.isEmpty else {
            return ActiveLinePair(
                index: -1,
                topLine: "No lyrics found for this track",
                bottomLine: style == .singleLine ? "" : "Tap Custom Lyrics in app to paste or sync",
                activeSlot: .top,
                activeLineText: "No lyrics found"
            )
        }

        let effectiveMs = max(0, playbackMs + offsetMs)

        // Before the first timestamped line begins
        if effectiveMs < lines[0].timeMs {
            let first = lines[0].text
            let second = lines.count > 1 ? lines[1].text : ""
            switch style {
            case .moveUpScroll:
                return ActiveLinePair(
                    index: -1,
                    topLine: "♪  ♪  ♪",
                    bottomLine: first,
                    activeSlot: .none,
                    activeLineText: "♪  \(first)"
                )
            case .ktvAlternating:
                return ActiveLinePair(
                    index: -1,
                    topLine: first,
                    bottomLine: second,
                    activeSlot: .none,
                    activeLineText: "♪  \(first)"
                )
            case .singleLine:
                return ActiveLinePair(
                    index: -1,
                    topLine: "♪  ♪  ♪",
                    bottomLine: "",
                    activeSlot: .none,
                    activeLineText: "♪  \(first)"
                )
            }
        }

        // Binary search for the last line with timeMs <= effectiveMs
        var low = 0
        var high = lines.count - 1
        var activeIdx = 0

        while low <= high {
            let mid = (low + high) / 2
            if lines[mid].timeMs <= effectiveMs {
                activeIdx = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }

        let current = lines[activeIdx].text
        let upcoming: String
        if activeIdx + 1 < lines.count {
            upcoming = lines[activeIdx + 1].text
        } else {
            upcoming = isSynced ? "♪  ♪  ♪" : ""
        }

        switch style {
        case .moveUpScroll:
            // Current line moves up to TOP (active); next upcoming line previews on BOTTOM
            return ActiveLinePair(
                index: activeIdx,
                topLine: current,
                bottomLine: upcoming,
                activeSlot: .top,
                activeLineText: current
            )
        case .ktvAlternating:
            if activeIdx % 2 == 0 {
                return ActiveLinePair(
                    index: activeIdx,
                    topLine: current,
                    bottomLine: upcoming,
                    activeSlot: .top,
                    activeLineText: current
                )
            } else {
                return ActiveLinePair(
                    index: activeIdx,
                    topLine: upcoming,
                    bottomLine: current,
                    activeSlot: .bottom,
                    activeLineText: current
                )
            }
        case .singleLine:
            return ActiveLinePair(
                index: activeIdx,
                topLine: current,
                bottomLine: "",
                activeSlot: .top,
                activeLineText: current
            )
        }
    }
}

public enum LRCParser {
    /// Parses standard & multi-tag LRC files (LRCLIB, NetEase, QQ Music) or falls back to estimated timing for plain lyrics.
    public static func parse(
        rawText: String,
        translationLRC: String? = nil,
        fallbackDurationMs: Int = 210_000
    ) -> (lines: [LyricLine], isSynced: Bool, embeddedOffsetMs: Int) {
        let decoded = toTraditionalChinese(decodeHTMLEntities(rawText))
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let tagRegex = try? NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{2})(?:[\.:](\d{1,3}))?\]"#)
        let offsetRegex = try? NSRegularExpression(pattern: #"\[offset:\s*([+-]?\d+)\s*\]"#, options: [.caseInsensitive])
        let metaTagRegex = try? NSRegularExpression(pattern: #"^\[(ti|ar|al|au|by|length|re|ve|id|hash|total|sign|qq|offset):.*\]$"#, options: [.caseInsensitive])

        var embeddedOffsetMs = 0
        var parsedLines: [LyricLine] = []
        var plainCandidates: [String] = []

        for rawLine in decoded.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            // Check [offset:+/-ms]
            if let offsetRegex,
               let match = offsetRegex.firstMatch(in: line, range: NSRange(line.startIndex..<line.endIndex, in: line)),
               let valRange = Range(match.range(at: 1), in: line),
               let val = Int(line[valRange]) {
                embeddedOffsetMs = val
                continue
            }

            let fullNSRange = NSRange(line.startIndex..<line.endIndex, in: line)
            let matches = tagRegex?.matches(in: line, range: fullNSRange) ?? []

            if !matches.isEmpty {
                // Extract lyric text after all leading/inline time tags
                var textPart = line
                if let tagRegex {
                    textPart = tagRegex.stringByReplacingMatches(
                        in: line,
                        options: [],
                        range: fullNSRange,
                        withTemplate: ""
                    ).trimmingCharacters(in: .whitespacesAndNewlines)
                }

                // Skip empty instrumental markers only if truly empty; replace blank synced beats with musical note
                let displayLine = textPart.isEmpty ? "♪  ♪  ♪" : textPart

                for match in matches {
                    guard let minRange = Range(match.range(at: 1), in: line),
                          let secRange = Range(match.range(at: 2), in: line),
                          let mins = Int(line[minRange]),
                          let secs = Int(line[secRange]) else {
                        continue
                    }

                    var millis = 0
                    if match.range(at: 3).location != NSNotFound,
                       let fracRange = Range(match.range(at: 3), in: line) {
                        let fracStr = String(line[fracRange])
                        if fracStr.count == 1 {
                            millis = (Int(fracStr) ?? 0) * 100
                        } else if fracStr.count == 2 {
                            millis = (Int(fracStr) ?? 0) * 10
                        } else {
                            millis = Int(fracStr.prefix(3)) ?? 0
                        }
                    }

                    let totalMs = (mins * 60 + secs) * 1000 + millis
                    parsedLines.append(LyricLine(timeMs: totalMs, text: displayLine))
                }
            } else {
                // Skip pure LRC metadata lines like [ti:Song]
                if let metaTagRegex,
                   metaTagRegex.firstMatch(in: line, range: fullNSRange) != nil {
                    continue
                }
                plainCandidates.append(line)
            }
        }

        if !parsedLines.isEmpty {
            parsedLines.sort { $0.timeMs < $1.timeMs }

            // Deduplicate consecutive identical blank "♪  ♪  ♪" markers
            var cleaned: [LyricLine] = []
            for item in parsedLines {
                if item.text == "♪  ♪  ♪", cleaned.last?.text == "♪  ♪  ♪" {
                    continue
                }
                cleaned.append(item)
            }

            // Attach optional translations by matching timestamps within 400ms
            if let translationLRC, !translationLRC.isEmpty {
                let transParsed = parse(rawText: translationLRC, translationLRC: nil, fallbackDurationMs: fallbackDurationMs).lines
                if !transParsed.isEmpty {
                    for i in cleaned.indices {
                        if let match = transParsed.first(where: { abs($0.timeMs - cleaned[i].timeMs) <= 400 && $0.text != "♪  ♪  ♪" }) {
                            cleaned[i].translation = match.text
                        }
                    }
                }
            }

            return (cleaned, true, embeddedOffsetMs)
        }

        // Plain-text fallback: distribute lines across track duration so user still sees lyrics progress
        guard !plainCandidates.isEmpty else {
            return ([], false, 0)
        }

        let safeDuration = max(30_000, fallbackDurationMs)
        let usableSpan = Int(Double(safeDuration) * 0.88)
        let startPad = 4_000
        let step = max(2_500, usableSpan / max(1, plainCandidates.count))

        let estimated = plainCandidates.enumerated().map { idx, text in
            LyricLine(timeMs: startPad + idx * step, text: text)
        }
        return (estimated, false, 0)
    }

    /// Formats a LyricLine array back into standard `.lrc` format.
    public static func serializeToLRC(lines: [LyricLine]) -> String {
        lines.map { line in
            let mins = line.timeMs / 60_000
            let secs = (line.timeMs % 60_000) / 1000
            let centis = (line.timeMs % 1000) / 10
            return String(format: "[%02d:%02d.%02d]%@", mins, secs, centis, line.text)
        }.joined(separator: "\n")
    }

    /// Converts any Simplified Chinese characters (e.g. from NetEase, QQ Music, or LRCLIB)
    /// into Traditional Chinese on-device using Apple's built-in ICU transform.
    public static func toTraditionalChinese(_ input: String) -> String {
        input.applyingTransform(StringTransform(rawValue: "Simplified-Traditional"), reverse: false) ?? input
    }

    /// Decodes numeric and named HTML entities commonly returned by QQ Music (`&#58;`, `&#46;`, `&#10;`, `&#32;`, `&apos;`).
    public static func decodeHTMLEntities(_ input: String) -> String {
        var result = input
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")

        // Decode numeric decimal entities &#123;
        if let regex = try? NSRegularExpression(pattern: #"&#(\d+);"#) {
            let matches = regex.matches(in: result, range: NSRange(result.startIndex..<result.endIndex, in: result))
            for match in matches.reversed() {
                if let numRange = Range(match.range(at: 1), in: result),
                   let fullRange = Range(match.range(at: 0), in: result),
                   let code = UInt32(result[numRange]),
                   let scalar = UnicodeScalar(code) {
                    result.replaceSubrange(fullRange, with: String(Character(scalar)))
                }
            }
        }

        result = result.replacingOccurrences(of: "&amp;", with: "&")
        return result
    }
}
