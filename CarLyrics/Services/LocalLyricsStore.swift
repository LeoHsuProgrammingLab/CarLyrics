import Foundation

public actor LocalLyricsStore {
    /// Negative cache ("no lyrics found") expires after 30 days so newly uploaded lyrics get picked up later.
    public static let negativeCacheTTL: TimeInterval = 30 * 24 * 60 * 60

    private let baseDirectory: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(customDirectory: URL? = nil) {
        if let customDirectory {
            self.baseDirectory = customDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.baseDirectory = appSupport.appendingPathComponent("CarLyricsCache", isDirectory: true)
        }

        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec

        try? FileManager.default.createDirectory(at: self.baseDirectory, withIntermediateDirectories: true)
    }

    /// Loads a cached LyricDocument.
    /// - Positive lyrics & Custom overrides never expire.
    /// - Negative cache entries (`source == .none`) remain valid for 30 days to avoid repeat online misses.
    public func load(for track: TrackInfo, now: Date = Date()) -> LyricDocument? {
        if let exact = readDocument(key: track.cacheKey), isValidCacheEntry(exact, now: now) {
            return exact
        }
        if let normalized = readDocument(key: track.normalizedTitleArtistKey), isValidCacheEntry(normalized, now: now) {
            return normalized
        }
        return nil
    }

    public func hasValidCache(for track: TrackInfo, now: Date = Date()) -> Bool {
        load(for: track, now: now) != nil
    }

    public func save(_ document: LyricDocument, for track: TrackInfo) {
        writeDocument(document, key: track.cacheKey)
        // Also index by normalized title+artist so single/album duplicates hit cache offline
        writeDocument(document, key: track.normalizedTitleArtistKey)
    }

    public func updateOffset(offsetMs: Int, for track: TrackInfo) -> LyricDocument? {
        guard var existing = load(for: track) else { return nil }
        existing.offsetMs = offsetMs
        existing.updatedAt = Date()
        save(existing, for: track)
        return existing
    }

    public func allCachedDocuments() -> [LyricDocument] {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: baseDirectory,
            includingPropertiesForKeys: nil
        ) else {
            return []
        }

        var seenKeys = Set<String>()
        var docs: [LyricDocument] = []

        for url in urls where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url),
                  let doc = try? decoder.decode(LyricDocument.self, from: data) else {
                continue
            }
            let dedupKey = "\(doc.trackTitle.lowercased())::\(doc.artistName.lowercased())"
            if seenKeys.insert(dedupKey).inserted {
                docs.append(doc)
            }
        }

        return docs.sorted { $0.updatedAt > $1.updatedAt }
    }

    /// Clears auto-fetched online cache (including 30-day negative misses) while preserving user-created Custom lyrics.
    public func clearOnlineCache() {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: baseDirectory,
            includingPropertiesForKeys: nil
        ) else {
            return
        }

        for url in urls where url.pathExtension == "json" {
            if let data = try? Data(contentsOf: url),
               let doc = try? decoder.decode(LyricDocument.self, from: data),
               doc.source == .custom {
                continue
            }
            try? FileManager.default.removeItem(at: url)
        }
    }

    // MARK: - Private File Helpers

    private func isValidCacheEntry(_ doc: LyricDocument, now: Date) -> Bool {
        if doc.source == .none || doc.lines.isEmpty {
            // Negative cache entry: valid for 30 days
            return now.timeIntervalSince(doc.updatedAt) < Self.negativeCacheTTL
        }
        return true
    }

    private func fileURL(for key: String) -> URL {
        let safeName = key
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
        return baseDirectory.appendingPathComponent("\(safeName).json")
    }

    private func readDocument(key: String) -> LyricDocument? {
        let url = fileURL(for: key)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(LyricDocument.self, from: data)
    }

    private func writeDocument(_ doc: LyricDocument, key: String) {
        try? FileManager.default.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        guard let data = try? encoder.encode(doc) else { return }
        try? data.write(to: fileURL(for: key), options: [.atomic])
    }
}
