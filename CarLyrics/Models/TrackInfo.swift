import Foundation

public struct TrackInfo: Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let artist: String
    public let album: String
    public let durationMs: Int
    public let artworkURL: String?

    public init(
        id: String,
        title: String,
        artist: String,
        album: String,
        durationMs: Int,
        artworkURL: String? = nil
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.durationMs = durationMs
        self.artworkURL = artworkURL
    }

    public var durationSeconds: Int {
        max(1, Int((Double(durationMs) / 1000.0).rounded()))
    }

    /// Deterministic cache key for local storage.
    public var cacheKey: String {
        if !id.isEmpty {
            return "spotify_\(id)"
        }
        return Self.normalizedKey(title: title, artist: artist)
    }

    public var normalizedTitleArtistKey: String {
        Self.normalizedKey(title: cleanedTitle, artist: primaryArtist)
    }

    /// Strips Spotify-specific noise (" - Remastered 2011", "(feat. X)", "[Radio Edit]")
    /// to maximize matches on LRCLIB, NetEase, and QQ Music.
    public var cleanedTitle: String {
        Self.cleanTrackTitle(title)
    }

    public var primaryArtist: String {
        let parts = artist.components(separatedBy: ",")
        return (parts.first ?? artist).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func cleanTrackTitle(_ raw: String) -> String {
        var result = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        // Remove trailing " - Remastered...", " - 2011 Remaster", " - Live...", " - Single Version", " - From ..."
        let dashPatterns = [
            #"\s+-\s+(\d{4}\s+)?remaster(ed)?.*$"#,
            #"\s+-\s+from\s+.*$"#,
            #"\s+-\s+(radio\s+edit|single\s+version|album\s+version|live|mono|stereo|acoustic|instrumental).*$"#
        ]
        for pattern in dashPatterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                let range = NSRange(result.startIndex..<result.endIndex, in: result)
                result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "")
            }
        }

        // Remove parenthetical / bracketed "(feat. ...)", "(ft. ...)", "(Remastered ...)", "[Remastered ...]"
        let bracketPatterns = [
            #"\s*[\(\[]\s*(feat\.?|ft\.?|featuring)\s+[^\)\]]+[\)\]]"#,
            #"\s*[\(\[]\s*(\d{4}\s+)?remaster(ed)?[^\)\]]*[\)\]]"#,
            #"\s*[\(\[]\s*(official\s+audio|official\s+video|lyric\s+video)[^\)\]]*[\)\]]"#
        ]
        for pattern in bracketPatterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                let range = NSRange(result.startIndex..<result.endIndex, in: result)
                result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "")
            }
        }

        let trimmed = result.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? raw : trimmed
    }

    public static func normalizedKey(title: String, artist: String) -> String {
        let raw = "\(cleanTrackTitle(title).lowercased())::\(artist.lowercased())"
        let allowed = raw.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == ":" }
        return String(String.UnicodeScalarView(allowed))
    }
}
