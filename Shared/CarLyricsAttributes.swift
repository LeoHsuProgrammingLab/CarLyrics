import Foundation

/// Which row is currently highlighted in KTV alternating 2-line mode.
public enum ActiveLyricSlot: Int, Codable, Hashable, Sendable {
    case none = 0
    case top = 1
    case bottom = 2
}

#if canImport(ActivityKit) && os(iOS)
import ActivityKit

public struct CarLyricsAttributes: ActivityAttributes, Sendable {
    public struct ContentState: Codable, Hashable, Sendable {
        public var trackTitle: String
        public var artistName: String
        public var topLine: String
        public var bottomLine: String
        public var activeSlot: ActiveLyricSlot
        public var activeLineText: String
        public var sourceBadge: String
        public var isPlaying: Bool
        public var lineIndex: Int
        public var totalLines: Int

        public init(
            trackTitle: String,
            artistName: String,
            topLine: String,
            bottomLine: String,
            activeSlot: ActiveLyricSlot,
            activeLineText: String,
            sourceBadge: String,
            isPlaying: Bool,
            lineIndex: Int,
            totalLines: Int
        ) {
            self.trackTitle = trackTitle
            self.artistName = artistName
            self.topLine = topLine
            self.bottomLine = bottomLine
            self.activeSlot = activeSlot
            self.activeLineText = activeLineText
            self.sourceBadge = sourceBadge
            self.isPlaying = isPlaying
            self.lineIndex = lineIndex
            self.totalLines = totalLines
        }

        /// Clamps payload fields well under ActivityKit's strict 4 KB limit.
        public func sanitized() -> ContentState {
            ContentState(
                trackTitle: Self.clamp(trackTitle, maxLength: 70),
                artistName: Self.clamp(artistName, maxLength: 60),
                topLine: Self.clamp(topLine, maxLength: 140),
                bottomLine: Self.clamp(bottomLine, maxLength: 140),
                activeSlot: activeSlot,
                activeLineText: Self.clamp(activeLineText, maxLength: 100),
                sourceBadge: Self.clamp(sourceBadge, maxLength: 16),
                isPlaying: isPlaying,
                lineIndex: lineIndex,
                totalLines: totalLines
            )
        }

        private static func clamp(_ text: String, maxLength: Int) -> String {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count > maxLength else { return trimmed }
            return String(trimmed.prefix(maxLength - 1)) + "…"
        }
    }

    public var sessionTitle: String

    public init(sessionTitle: String = "CarLyrics Drive Session") {
        self.sessionTitle = sessionTitle
    }
}
#endif
