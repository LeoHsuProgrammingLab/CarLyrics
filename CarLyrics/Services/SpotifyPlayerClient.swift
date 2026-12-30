import Foundation

public enum SpotifyLibraryError: LocalizedError, Sendable {
    case notAuthenticated
    case missingLibraryScope
    case requestFailed(Int)

    public var errorDescription: String? {
        switch self {
        case .notAuthenticated:
            return "Connect your Spotify account first."
        case .missingLibraryScope:
            return "Spotify needs library permission — tap Reconnect Spotify once to enable Wi-Fi Pre-Cache."
        case .requestFailed(let code):
            return "Spotify library request failed (HTTP \(code))."
        }
    }
}

public enum SpotifyPlaybackError: LocalizedError, Sendable {
    case missingToken
    case rateLimited(Int)
    case httpError(Int, String)
    case decodeFailed

    public var errorDescription: String? {
        switch self {
        case .missingToken:
            return "Spotify token expired — reconnect in Settings"
        case .rateLimited(let sec):
            return "Spotify rate-limited — retrying in \(sec)s"
        case .httpError(let code, let detail):
            if code == 403 {
                return "Spotify HTTP 403 (add your email in Spotify Dashboard → User Management)"
            }
            return detail.isEmpty ? "Spotify HTTP \(code)" : "Spotify HTTP \(code): \(detail)"
        case .decodeFailed:
            return "Spotify returned non-track item (e.g. podcast/ad)"
        }
    }
}

public struct SpotifyPlaybackState: Sendable {
    public let track: TrackInfo
    public let progressMs: Int
    public let isPlaying: Bool
    public let monotonicSampleUptime: TimeInterval
    public let rttMs: Int
}

public final class SpotifyPlayerClient {
    private enum PrefKeys {
        static let rateLimitUntilEpoch = "carlyrics.spotify_rate_limit_until_epoch.v1"
    }

    private let authManager: SpotifyAuthManager
    private var rateLimitUntilEpoch: TimeInterval {
        get { UserDefaults.standard.double(forKey: PrefKeys.rateLimitUntilEpoch) }
        set { UserDefaults.standard.set(newValue, forKey: PrefKeys.rateLimitUntilEpoch) }
    }

    public init(authManager: SpotifyAuthManager) {
        self.authManager = authManager
    }

    public func fetchCurrentlyPlaying() async throws -> SpotifyPlaybackState? {
        let nowEpoch = Date().timeIntervalSince1970
        if nowEpoch < rateLimitUntilEpoch {
            let remaining = max(1, Int((rateLimitUntilEpoch - nowEpoch).rounded(.up)))
            throw SpotifyPlaybackError.rateLimited(remaining)
        }

        guard let token = await authManager.validAccessToken() else {
            throw SpotifyPlaybackError.missingToken
        }

        return try await performRequest(
            endpoint: "https://api.spotify.com/v1/me/player/currently-playing",
            token: token,
            allowRetryOn401: true
        )
    }

    private func performRequest(
        endpoint: String,
        token: String,
        allowRetryOn401: Bool
    ) async throws -> SpotifyPlaybackState? {
        var request = URLRequest(url: URL(string: endpoint)!)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 6

        let requestStarted = ProcessInfo.processInfo.systemUptime
        let (data, response) = try await URLSession.shared.data(for: request)
        let responseUptime = ProcessInfo.processInfo.systemUptime
        let rttMs = max(0, Int(((responseUptime - requestStarted) * 1000.0).rounded()))
        let midpointUptime = requestStarted + (responseUptime - requestStarted) * 0.5

        guard let http = response as? HTTPURLResponse else {
            return nil
        }

        if http.statusCode != 200 {
            print("[CarLyrics] \(endpoint) -> HTTP \(http.statusCode)")
        }

        switch http.statusCode {
        case 204:
            return nil
        case 401 where allowRetryOn401:
            guard let refreshed = await authManager.validAccessToken(forceRefresh: true) else {
                throw SpotifyPlaybackError.httpError(401, "Reconnect Spotify in Settings")
            }
            return try await performRequest(endpoint: endpoint, token: refreshed, allowRetryOn401: false)
        case 429:
            let retryAfter = Int(Double(http.value(forHTTPHeaderField: "Retry-After") ?? "30") ?? 30)
            let waitSec = max(10, retryAfter)
            rateLimitUntilEpoch = Date().timeIntervalSince1970 + Double(waitSec)
            throw SpotifyPlaybackError.rateLimited(waitSec)
        case 200:
            guard let parsed = Self.parseCurrentlyPlayingJSON(
                data: data,
                sampleUptime: midpointUptime,
                rttMs: rttMs
            ) else {
                print("[CarLyrics] Decode failed for \(endpoint): \(String(data: data.prefix(200), encoding: .utf8) ?? "")")
                throw SpotifyPlaybackError.decodeFailed
            }
            return parsed
        default:
            let snippet = Self.extractSpotifyErrorMessage(from: data)
            print("[CarLyrics] Error body: \(snippet)")
            throw SpotifyPlaybackError.httpError(http.statusCode, snippet)
        }
    }

    private static func extractSpotifyErrorMessage(from data: Data) -> String {
        struct ErrWrapper: Decodable {
            struct Inner: Decodable { let message: String? }
            let error: Inner?
        }
        if let decoded = try? JSONDecoder().decode(ErrWrapper.self, from: data),
           let msg = decoded.error?.message {
            return msg
        }
        return String(data: data.prefix(80), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private struct CurrentlyPlayingDTO: Decodable {
        struct ArtistDTO: Decodable {
            let name: String
        }
        struct ImageDTO: Decodable {
            let url: String
        }
        struct AlbumDTO: Decodable {
            let name: String?
            let images: [ImageDTO]?
        }
        struct ItemDTO: Decodable {
            let id: String?
            let name: String
            let duration_ms: Int?
            let artists: [ArtistDTO]?
            let album: AlbumDTO?
        }

        let progress_ms: Int?
        let is_playing: Bool?
        let item: ItemDTO?
    }

    private static func parseCurrentlyPlayingJSON(
        data: Data,
        sampleUptime: TimeInterval,
        rttMs: Int
    ) -> SpotifyPlaybackState? {
        guard let dto = try? JSONDecoder().decode(CurrentlyPlayingDTO.self, from: data),
              let item = dto.item else {
            return nil
        }

        let artistString = (item.artists ?? []).map(\.name).joined(separator: ", ")
        let track = TrackInfo(
            id: item.id ?? TrackInfo.normalizedKey(title: item.name, artist: artistString),
            title: item.name,
            artist: artistString.isEmpty ? "Unknown Artist" : artistString,
            album: item.album?.name ?? "",
            durationMs: max(1_000, item.duration_ms ?? 210_000),
            artworkURL: item.album?.images?.first?.url
        )

        return SpotifyPlaybackState(
            track: track,
            progressMs: max(0, dto.progress_ms ?? 0),
            isPlaying: dto.is_playing ?? false,
            monotonicSampleUptime: sampleUptime,
            rttMs: rttMs
        )
    }

    // MARK: - Wi-Fi Library Pre-Cache (Recently Played + Saved Tracks)

    private struct LibraryTrackWrapperDTO: Decodable {
        let track: CurrentlyPlayingDTO.ItemDTO?
    }

    private struct LibraryPageDTO: Decodable {
        let items: [LibraryTrackWrapperDTO]
    }

    /// Fetches up to 50 Recently Played + up to `maxSaved` Liked/Saved Spotify tracks for offline Wi-Fi lyrics pre-caching.
    public func fetchLibraryTracksForPrecache(maxSaved: Int = 100) async throws -> [TrackInfo] {
        guard let token = await authManager.validAccessToken() else {
            throw SpotifyLibraryError.notAuthenticated
        }

        var collected: [TrackInfo] = []
        var seenIDs = Set<String>()

        func appendTracks(_ items: [CurrentlyPlayingDTO.ItemDTO]) {
            for item in items {
                let artistString = (item.artists ?? []).map(\.name).joined(separator: ", ")
                let id = item.id ?? TrackInfo.normalizedKey(title: item.name, artist: artistString)
                guard seenIDs.insert(id).inserted else { continue }
                collected.append(
                    TrackInfo(
                        id: id,
                        title: item.name,
                        artist: artistString.isEmpty ? "Unknown Artist" : artistString,
                        album: item.album?.name ?? "",
                        durationMs: max(1_000, item.duration_ms ?? 210_000),
                        artworkURL: item.album?.images?.first?.url
                    )
                )
            }
        }

        // 1. Recently Played (up to 50)
        if let recentURL = URL(string: "https://api.spotify.com/v1/me/player/recently-played?limit=50") {
            let recentItems = try await fetchLibraryPage(url: recentURL, token: token, allowRetryOn401: true)
            appendTracks(recentItems)
        }

        // 2. Saved / Liked Songs (paginated 50 at a time)
        var offset = 0
        while offset < maxSaved {
            let pageLimit = min(50, maxSaved - offset)
            guard let savedURL = URL(string: "https://api.spotify.com/v1/me/tracks?limit=\(pageLimit)&offset=\(offset)") else {
                break
            }
            let savedItems = try await fetchLibraryPage(url: savedURL, token: token, allowRetryOn401: true)
            appendTracks(savedItems)
            if savedItems.count < pageLimit {
                break
            }
            offset += pageLimit
        }

        return collected
    }

    private func fetchLibraryPage(
        url: URL,
        token: String,
        allowRetryOn401: Bool
    ) async throws -> [CurrentlyPlayingDTO.ItemDTO] {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 12

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { return [] }

        switch http.statusCode {
        case 200:
            let page = try JSONDecoder().decode(LibraryPageDTO.self, from: data)
            return page.items.compactMap(\.track)
        case 401 where allowRetryOn401:
            guard let refreshed = await authManager.validAccessToken(forceRefresh: true) else {
                throw SpotifyLibraryError.notAuthenticated
            }
            return try await fetchLibraryPage(url: url, token: refreshed, allowRetryOn401: false)
        case 403:
            throw SpotifyLibraryError.missingLibraryScope
        default:
            throw SpotifyLibraryError.requestFailed(http.statusCode)
        }
    }
}
