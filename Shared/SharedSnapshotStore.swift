import Foundation

public struct CarLyricsSnapshot: Codable, Equatable, Sendable {
    public var trackTitle: String
    public var artistName: String
    public var currentLine: String
    public var nextLine: String
    public var sourceBadge: String
    public var isSessionActive: Bool
    public var updatedAt: Date

    public init(
        trackTitle: String,
        artistName: String,
        currentLine: String,
        nextLine: String,
        sourceBadge: String,
        isSessionActive: Bool,
        updatedAt: Date = Date()
    ) {
        self.trackTitle = trackTitle
        self.artistName = artistName
        self.currentLine = currentLine
        self.nextLine = nextLine
        self.sourceBadge = sourceBadge
        self.isSessionActive = isSessionActive
        self.updatedAt = updatedAt
    }

    public static let placeholder = CarLyricsSnapshot(
        trackTitle: "Tap to Start CarLyrics",
        artistName: "Spotify -> CarPlay Sync",
        currentLine: "Start Drive Mode before locking iPhone",
        nextLine: "Live lyrics appear on CarPlay Dashboard",
        sourceBadge: "Ready",
        isSessionActive: false
    )
}

public enum SharedSnapshotStore {
    private static let storageKey = "carlyrics.latest_snapshot.v1"

    /// Uses an optional App Group if configured in Info.plist (`CarLyricsAppGroup`),
    /// otherwise falls back cleanly to standard UserDefaults so Personal Team builds never fail signing.
    private static var defaults: UserDefaults {
        if let groupID = Bundle.main.object(forInfoDictionaryKey: "CarLyricsAppGroup") as? String,
           !groupID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let shared = UserDefaults(suiteName: groupID) {
            return shared
        }
        return .standard
    }

    public static func save(_ snapshot: CarLyricsSnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        defaults.set(data, forKey: storageKey)
    }

    public static func load() -> CarLyricsSnapshot {
        guard let data = defaults.data(forKey: storageKey),
              let snapshot = try? JSONDecoder().decode(CarLyricsSnapshot.self, from: data) else {
            return .placeholder
        }
        return snapshot
    }
}
