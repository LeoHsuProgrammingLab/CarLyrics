import Foundation

/// Multi-source lyrics resolver:
/// 1. Local Custom Overrides & Offline Disk Cache
/// 2. LRCLIB (Global + Indie open LRC database)
/// 3. NetEase Cloud Music (Strong C-Pop, J-Pop, Anime, Covers)
/// 4. QQ Music (Strong Mandarin, Cantonese, K-Pop, Regional releases)
public final class LyricsResolver: Sendable {
    private let store: LocalLyricsStore

    public init(store: LocalLyricsStore) {
        self.store = store
    }

    public func resolve(
        for track: TrackInfo,
        forcedSource: LyricSource? = nil
    ) async -> LyricDocument {
        // 0. Check local custom override, offline lyrics cache, OR valid 30-day negative cache
        //    unless user explicitly forced a specific online provider
        if forcedSource == nil, let cached = await store.load(for: track) {
            return cached
        }

        // Preserve any user-configured timing offset if re-fetching online lyrics
        let previousOffset = (await store.load(for: track))?.offsetMs ?? 0

        if let forcedSource {
            if let doc = await querySingleSource(forcedSource, track: track, inheritedOffsetMs: previousOffset) {
                await store.save(doc, for: track)
                return doc
            }
        } else {
            var plainFallback: LyricDocument?

            // Chain: LRCLIB -> NetEase -> QQ Music
            for provider in [LyricSource.lrclib, .netease, .qqMusic] {
                if let candidate = await querySingleSource(provider, track: track, inheritedOffsetMs: previousOffset) {
                    if candidate.isSynced {
                        await store.save(candidate, for: track)
                        return candidate
                    } else if plainFallback == nil {
                        // Hold plain unsynced lyrics in reserve while checking remaining providers for time-synced .lrc
                        plainFallback = candidate
                    }
                }
            }

            if let plainFallback {
                await store.save(plainFallback, for: track)
                return plainFallback
            }
        }

        let notFoundDoc = LyricDocument(
            trackKey: track.cacheKey,
            trackTitle: track.title,
            artistName: track.artist,
            source: .none,
            isSynced: false,
            lines: [],
            rawText: "",
            offsetMs: previousOffset,
            updatedAt: Date()
        )
        // Persist 30-day negative cache on auto-fallback so instrumental/obscure songs don't waste cellular data on repeat plays
        if forcedSource == nil {
            await store.save(notFoundDoc, for: track)
        }
        return notFoundDoc
    }

    private func querySingleSource(
        _ source: LyricSource,
        track: TrackInfo,
        inheritedOffsetMs: Int
    ) async -> LyricDocument? {
        switch source {
        case .lrclib:
            return await fetchFromLRCLIB(track: track, inheritedOffsetMs: inheritedOffsetMs)
        case .netease:
            return await fetchFromNetEase(track: track, inheritedOffsetMs: inheritedOffsetMs)
        case .qqMusic:
            return await fetchFromQQMusic(track: track, inheritedOffsetMs: inheritedOffsetMs)
        default:
            return nil
        }
    }

    // MARK: - 1. LRCLIB

    private struct LRCLIBRecord: Decodable {
        let trackName: String?
        let artistName: String?
        let duration: Double?
        let instrumental: Bool?
        let plainLyrics: String?
        let syncedLyrics: String?
    }

    private func fetchFromLRCLIB(track: TrackInfo, inheritedOffsetMs: Int) async -> LyricDocument? {
        // Attempt 1: Exact /api/get
        var getComp = URLComponents(string: "https://lrclib.net/api/get")!
        getComp.queryItems = [
            URLQueryItem(name: "track_name", value: track.cleanedTitle),
            URLQueryItem(name: "artist_name", value: track.primaryArtist),
            URLQueryItem(name: "album_name", value: track.album),
            URLQueryItem(name: "duration", value: String(track.durationSeconds))
        ]
        if let url = getComp.url,
           let data = await performGET(url: url, headers: ["User-Agent": "CarLyrics/1.0 (local-ios)"]),
           let exact = try? JSONDecoder().decode(LRCLIBRecord.self, from: data),
           let doc = buildLRCLIBDoc(from: exact, track: track, inheritedOffsetMs: inheritedOffsetMs),
           doc.isSynced {
            return doc
        }

        // Attempt 2: Fuzzy /api/search
        var searchComp = URLComponents(string: "https://lrclib.net/api/search")!
        searchComp.queryItems = [
            URLQueryItem(name: "q", value: "\(track.cleanedTitle) \(track.primaryArtist)")
        ]
        guard let searchURL = searchComp.url,
              let data = await performGET(url: searchURL, headers: ["User-Agent": "CarLyrics/1.0 (local-ios)"]),
              let records = try? JSONDecoder().decode([LRCLIBRecord].self, from: data),
              !records.isEmpty else {
            return nil
        }

        // Rank records: synced first, duration closest, title match
        let ranked = records.sorted { lhs, rhs in
            scoreLRCLIB(lhs, target: track) > scoreLRCLIB(rhs, target: track)
        }

        for item in ranked {
            if let doc = buildLRCLIBDoc(from: item, track: track, inheritedOffsetMs: inheritedOffsetMs) {
                return doc
            }
        }
        return nil
    }

    private func scoreLRCLIB(_ rec: LRCLIBRecord, target: TrackInfo) -> Int {
        var score = 0
        if let synced = rec.syncedLyrics, !synced.isEmpty { score += 100 }
        else if let plain = rec.plainLyrics, !plain.isEmpty { score += 25 }

        if let dur = rec.duration {
            let diff = abs(Int(dur.rounded()) - target.durationSeconds)
            if diff <= 3 { score += 50 }
            else if diff <= 10 { score += 25 }
            else if diff > 25 { score -= 40 }
        }
        if let name = rec.trackName,
           TrackInfo.cleanTrackTitle(name).localizedCaseInsensitiveContains(target.cleanedTitle) {
            score += 30
        }
        if let artist = rec.artistName,
           artist.localizedCaseInsensitiveContains(target.primaryArtist) {
            score += 25
        }
        return score
    }

    private func buildLRCLIBDoc(
        from rec: LRCLIBRecord,
        track: TrackInfo,
        inheritedOffsetMs: Int
    ) -> LyricDocument? {
        if let synced = rec.syncedLyrics, !synced.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let parsed = LRCParser.parse(rawText: synced, fallbackDurationMs: track.durationMs)
            guard !parsed.lines.isEmpty else { return nil }
            return LyricDocument(
                trackKey: track.cacheKey,
                trackTitle: track.title,
                artistName: track.artist,
                source: .lrclib,
                isSynced: parsed.isSynced,
                lines: parsed.lines,
                rawText: LRCParser.toTraditionalChinese(synced),
                offsetMs: inheritedOffsetMs != 0 ? inheritedOffsetMs : parsed.embeddedOffsetMs
            )
        }

        if let plain = rec.plainLyrics, !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let parsed = LRCParser.parse(rawText: plain, fallbackDurationMs: track.durationMs)
            guard !parsed.lines.isEmpty else { return nil }
            return LyricDocument(
                trackKey: track.cacheKey,
                trackTitle: track.title,
                artistName: track.artist,
                source: .lrclib,
                isSynced: false,
                lines: parsed.lines,
                rawText: LRCParser.toTraditionalChinese(plain),
                offsetMs: inheritedOffsetMs
            )
        }
        return nil
    }

    // MARK: - 2. NetEase Cloud Music

    private struct NetEaseSearchResponse: Decodable {
        struct ArtistItem: Decodable {
            let name: String
        }
        struct SongItem: Decodable {
            let id: Int
            let name: String
            // Supports both `cloudsearch/pc` (`ar`, `dt`) and `search/get` (`artists`, `duration`)
            let ar: [ArtistItem]?
            let artists: [ArtistItem]?
            let dt: Int?
            let duration: Int?

            var artistNames: String {
                (ar ?? artists ?? []).map(\.name).joined(separator: ", ")
            }
            var durationMs: Int? {
                dt ?? duration
            }
        }
        struct ResultBody: Decodable {
            let songs: [SongItem]?
        }
        let result: ResultBody?
    }

    private struct NetEaseLyricResponse: Decodable {
        struct LyricBlock: Decodable {
            let lyric: String?
        }
        let lrc: LyricBlock?
        let tlyric: LyricBlock?
    }

    private func fetchFromNetEase(track: TrackInfo, inheritedOffsetMs: Int) async -> LyricDocument? {
        let headers = [
            "Referer": "https://music.163.com/",
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36",
            "Cookie": "os=pc; appver=2.9.7"
        ]

        let query = "\(track.cleanedTitle) \(track.primaryArtist)"
        let searchEndpoints = [
            "https://music.163.com/api/cloudsearch/pc",
            "https://music.163.com/api/search/get"
        ]

        var candidateSongs: [NetEaseSearchResponse.SongItem] = []
        for endpoint in searchEndpoints {
            guard let url = URL(string: endpoint) else { continue }
            let form = [
                "s": query,
                "type": "1",
                "offset": "0",
                "limit": "8"
            ]
            if let data = await performFormPOST(url: url, params: form, headers: headers),
               let decoded = try? JSONDecoder().decode(NetEaseSearchResponse.self, from: data),
               let songs = decoded.result?.songs,
               !songs.isEmpty {
                candidateSongs = songs
                break
            }
        }

        guard !candidateSongs.isEmpty else { return nil }

        let rankedSongs = candidateSongs.sorted { lhs, rhs in
            scoreCandidate(
                title: lhs.name,
                artist: lhs.artistNames,
                durationMs: lhs.durationMs,
                target: track
            ) > scoreCandidate(
                title: rhs.name,
                artist: rhs.artistNames,
                durationMs: rhs.durationMs,
                target: track
            )
        }

        for song in rankedSongs.prefix(3) {
            var comp = URLComponents(string: "https://music.163.com/api/song/lyric")!
            comp.queryItems = [
                URLQueryItem(name: "os", value: "pc"),
                URLQueryItem(name: "id", value: String(song.id)),
                URLQueryItem(name: "lv", value: "-1"),
                URLQueryItem(name: "kv", value: "-1"),
                URLQueryItem(name: "tv", value: "-1")
            ]
            guard let lyricURL = comp.url,
                  let data = await performGET(url: lyricURL, headers: headers),
                  let resp = try? JSONDecoder().decode(NetEaseLyricResponse.self, from: data),
                  let rawLRC = resp.lrc?.lyric,
                  !rawLRC.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                continue
            }

            let parsed = LRCParser.parse(
                rawText: LRCParser.toTraditionalChinese(rawLRC),
                translationLRC: resp.tlyric?.lyric,
                fallbackDurationMs: track.durationMs
            )
            guard !parsed.lines.isEmpty else { continue }

            return LyricDocument(
                trackKey: track.cacheKey,
                trackTitle: track.title,
                artistName: track.artist,
                source: .netease,
                isSynced: parsed.isSynced,
                lines: parsed.lines,
                rawText: LRCParser.toTraditionalChinese(rawLRC),
                offsetMs: inheritedOffsetMs != 0 ? inheritedOffsetMs : parsed.embeddedOffsetMs
            )
        }

        return nil
    }

    // MARK: - 3. QQ Music

    private struct QQSearchResponse: Decodable {
        struct Singer: Decodable { let name: String }
        struct Song: Decodable {
            let mid: String?
            let songmid: String?
            let name: String
            let interval: Int?
            let singer: [Singer]?

            var effectiveMid: String? { mid ?? songmid }
            var artistNames: String { (singer ?? []).map(\.name).joined(separator: ", ") }
        }
        struct SongWrapper: Decodable { let list: [Song]? }
        struct BodyWrapper: Decodable { let song: SongWrapper? }
        struct DataWrapper: Decodable { let body: BodyWrapper? }
        struct ReqWrapper: Decodable { let data: DataWrapper? }

        let req_1: ReqWrapper?
    }

    private struct QQLyricResponse: Decodable {
        let lyric: String?
        let trans: String?
    }

    private func fetchFromQQMusic(track: TrackInfo, inheritedOffsetMs: Int) async -> LyricDocument? {
        guard let searchURL = URL(string: "https://u.y.qq.com/cgi-bin/musicu.fcg") else { return nil }
        let query = "\(track.cleanedTitle) \(track.primaryArtist)"
        let payload: [String: Any] = [
            "comm": ["ct": 19, "cv": 1845, "uin": "0"],
            "req_1": [
                "module": "music.search.SearchCgiService",
                "method": "DoSearchForQQMusicDesktop",
                "param": [
                    "search_type": 0,
                    "query": query,
                    "page_num": 1,
                    "num_per_page": 8
                ]
            ]
        ]

        let headers = [
            "Content-Type": "application/json",
            "Referer": "https://y.qq.com/",
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36"
        ]

        guard let bodyData = try? JSONSerialization.data(withJSONObject: payload),
              let searchData = await performRawPOST(url: searchURL, body: bodyData, headers: headers),
              let searchResp = try? JSONDecoder().decode(QQSearchResponse.self, from: searchData),
              let songs = searchResp.req_1?.data?.body?.song?.list,
              !songs.isEmpty else {
            return nil
        }

        let ranked = songs.sorted { lhs, rhs in
            scoreCandidate(
                title: lhs.name,
                artist: lhs.artistNames,
                durationMs: lhs.interval.map { $0 * 1000 },
                target: track
            ) > scoreCandidate(
                title: rhs.name,
                artist: rhs.artistNames,
                durationMs: rhs.interval.map { $0 * 1000 },
                target: track
            )
        }

        for song in ranked.prefix(3) {
            guard let mid = song.effectiveMid, !mid.isEmpty else { continue }
            var comp = URLComponents(string: "https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg")!
            comp.queryItems = [
                URLQueryItem(name: "format", value: "json"),
                URLQueryItem(name: "nobase64", value: "0"),
                URLQueryItem(name: "g_tk", value: "5381"),
                URLQueryItem(name: "songmid", value: mid)
            ]

            guard let lyricURL = comp.url,
                  let rawData = await performGET(
                    url: lyricURL,
                    headers: [
                        "Referer": "https://y.qq.com/portal/player.html",
                        "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36"
                    ]
                  ),
                  let jsonData = Self.unwrapPossibleJSONP(rawData),
                  let lyricResp = try? JSONDecoder().decode(QQLyricResponse.self, from: jsonData),
                  let encodedLyric = lyricResp.lyric,
                  let decodedLRC = Self.decodeBase64OrPlain(encodedLyric),
                  !decodedLRC.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                continue
            }

            let decodedTrans = lyricResp.trans.flatMap { Self.decodeBase64OrPlain($0) }
            let parsed = LRCParser.parse(
                rawText: decodedLRC,
                translationLRC: decodedTrans,
                fallbackDurationMs: track.durationMs
            )
            guard !parsed.lines.isEmpty else { continue }

            return LyricDocument(
                trackKey: track.cacheKey,
                trackTitle: track.title,
                artistName: track.artist,
                source: .qqMusic,
                isSynced: parsed.isSynced,
                lines: parsed.lines,
                rawText: LRCParser.toTraditionalChinese(LRCParser.decodeHTMLEntities(decodedLRC)),
                offsetMs: inheritedOffsetMs != 0 ? inheritedOffsetMs : parsed.embeddedOffsetMs
            )
        }

        return nil
    }

    // MARK: - Candidate Scoring & Networking Helpers

    private func scoreCandidate(
        title: String,
        artist: String,
        durationMs: Int?,
        target: TrackInfo
    ) -> Int {
        var score = 0
        let cleanedCandidate = TrackInfo.cleanTrackTitle(title)

        if cleanedCandidate.caseInsensitiveCompare(target.cleanedTitle) == .orderedSame {
            score += 60
        } else if cleanedCandidate.localizedCaseInsensitiveContains(target.cleanedTitle)
            || target.cleanedTitle.localizedCaseInsensitiveContains(cleanedCandidate) {
            score += 35
        }

        if artist.localizedCaseInsensitiveContains(target.primaryArtist)
            || target.primaryArtist.localizedCaseInsensitiveContains(artist) {
            score += 40
        }

        if let durationMs, durationMs > 0 {
            let diffMs = abs(durationMs - target.durationMs)
            if diffMs <= 3_500 { score += 50 }
            else if diffMs <= 10_000 { score += 20 }
            else if diffMs > 25_000 { score -= 45 }
        }

        return score
    }

    private func performGET(url: URL, headers: [String: String]) async -> Data? {
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 8
        headers.forEach { req.setValue($1, forHTTPHeaderField: $0) }
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else {
            return nil
        }
        return data
    }

    private func performFormPOST(url: URL, params: [String: String], headers: [String: String]) async -> Data? {
        var comp = URLComponents()
        comp.queryItems = params.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let body = comp.percentEncodedQuery?.data(using: .utf8) else { return nil }
        var merged = headers
        merged["Content-Type"] = "application/x-www-form-urlencoded"
        return await performRawPOST(url: url, body: body, headers: merged)
    }

    private func performRawPOST(url: URL, body: Data, headers: [String: String]) async -> Data? {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = body
        req.timeoutInterval = 8
        headers.forEach { req.setValue($1, forHTTPHeaderField: $0) }
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else {
            return nil
        }
        return data
    }

    private static func unwrapPossibleJSONP(_ data: Data) -> Data? {
        guard let raw = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return nil
        }
        if raw.first == "{" {
            return data
        }
        guard let firstBrace = raw.firstIndex(of: "{"),
              let lastBrace = raw.lastIndex(of: "}"),
              firstBrace <= lastBrace else {
            return nil
        }
        return String(raw[firstBrace...lastBrace]).data(using: .utf8)
    }

    private static func decodeBase64OrPlain(_ value: String) -> String? {
        if let decodedData = Data(base64Encoded: value, options: [.ignoreUnknownCharacters]),
           let str = String(data: decodedData, encoding: .utf8) {
            return str
        }
        return value.contains("[") ? value : nil
    }
}
