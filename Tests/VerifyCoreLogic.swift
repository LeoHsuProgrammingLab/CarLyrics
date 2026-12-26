import Foundation

@main
struct VerifyCoreLogic {
    static func main() async {
        print("1. Verifying Spotify TrackInfo title normalization...")
        let noisy = TrackInfo(
            id: "abc123",
            title: "晴天 (feat. Test) - Remastered 2024",
            artist: "周杰倫, Another Artist",
            album: "葉惠美",
            durationMs: 269_000
        )
        assert(noisy.cleanedTitle == "晴天", "Expected cleanedTitle '晴天', got '\(noisy.cleanedTitle)'")
        assert(noisy.primaryArtist == "周杰倫", "Expected primaryArtist '周杰倫', got '\(noisy.primaryArtist)'")

        print("2. Verifying LRCParser multi-timestamp & QQ HTML entity decoding...")
        let qqEncodedLRC = "[ti&#58;Sunny]&#10;[offset&#58;200]&#10;[00&#58;05&#46;00][00&#58;25&#46;50]Chorus&#32;Line&#32;&apos;One&apos;&#10;[00&#58;12&#46;340]Second&#32;Verse"
        let parsed = LRCParser.parse(rawText: qqEncodedLRC, fallbackDurationMs: 60_000)
        assert(parsed.isSynced, "Expected synced LRC")
        assert(parsed.embeddedOffsetMs == 200, "Expected embeddedOffsetMs == 200, got \(parsed.embeddedOffsetMs)")
        assert(parsed.lines.count == 3, "Expected 3 expanded lines, got \(parsed.lines.count)")
        assert(parsed.lines[0].timeMs == 5_000 && parsed.lines[0].text == "Chorus Line 'One'")
        assert(parsed.lines[1].timeMs == 12_340 && parsed.lines[1].text == "Second Verse")
        assert(parsed.lines[2].timeMs == 25_500 && parsed.lines[2].text == "Chorus Line 'One'")

        print("3. Verifying Move-Up Scroll (default) & KTV Alternating transitions...")
        let doc = LyricDocument(
            trackKey: noisy.cacheKey,
            trackTitle: noisy.title,
            artistName: noisy.artist,
            source: .qqMusic,
            isSynced: true,
            lines: parsed.lines,
            rawText: qqEncodedLRC,
            offsetMs: 0
        )
        // Move-Up Scroll (default): Top is always current active line, Bottom moves up on next line
        let scrollIntro = doc.activeLinePair(at: 2_000, style: .moveUpScroll)
        assert(scrollIntro.activeSlot == .none && scrollIntro.topLine == "♪  ♪  ♪" && scrollIntro.bottomLine == "Chorus Line 'One'")

        let scrollL0 = doc.activeLinePair(at: 7_000, style: .moveUpScroll)
        assert(scrollL0.index == 0 && scrollL0.activeSlot == .top)
        assert(scrollL0.topLine == "Chorus Line 'One'" && scrollL0.bottomLine == "Second Verse")

        let scrollL1 = doc.activeLinePair(at: 14_000, style: .moveUpScroll)
        assert(scrollL1.index == 1 && scrollL1.activeSlot == .top)
        assert(scrollL1.topLine == "Second Verse" && scrollL1.bottomLine == "Chorus Line 'One'")

        // KTV Alternating (optional in Settings): Bottom lights up in place for odd lines
        let ktvL1 = doc.activeLinePair(at: 14_000, style: .ktvAlternating)
        assert(ktvL1.index == 1 && ktvL1.activeSlot == .bottom)
        assert(ktvL1.bottomLine == "Second Verse" && ktvL1.topLine == "Chorus Line 'One'")

        print("4. Verifying plain un-synced lyrics fallback timing estimation...")
        let plainParsed = LRCParser.parse(rawText: "First plain line\nSecond plain line\nThird plain line", fallbackDurationMs: 90_000)
        assert(!plainParsed.isSynced && plainParsed.lines.count == 3)
        assert(plainParsed.lines[0].timeMs < plainParsed.lines[1].timeMs)

        print("5. Verifying SilentAudioKeeper PCM WAV synthesis...")
        let wav = await MainActor.run {
            SilentAudioKeeper.makeSilentWAVData(durationSeconds: 2, sampleRate: 8_000)
        }
        assert(wav.count == 44 + (2 * 8_000 * 2), "Unexpected WAV byte size: \(wav.count)")
        assert(String(data: wav.prefix(4), encoding: .ascii) == "RIFF")

        print("6. Verifying LocalLyricsStore persistence & offset updates...")
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("CarLyricsTest_\(UUID().uuidString)")
        let store = LocalLyricsStore(customDirectory: tempDir)
        await store.save(doc, for: noisy)
        let loaded = await store.load(for: noisy)
        assert(loaded?.lines.count == 3)
        let shifted = await store.updateOffset(offsetMs: -500, for: noisy)
        assert(shifted?.offsetMs == -500)
        try? FileManager.default.removeItem(at: tempDir)

        print("7. Verifying Simplified-to-Traditional Chinese auto-conversion...")
        let scParsed = LRCParser.parse(rawText: "[00:12.50]故事的小黄花 从出生那年就飘着\n[00:17.00]网易云音乐 QQ音乐", fallbackDurationMs: 60_000)
        assert(scParsed.lines.count == 2)
        assert(scParsed.lines[0].text == "故事的小黃花 從出生那年就飄著", "Got: \(scParsed.lines[0].text)")
        assert(scParsed.lines[1].text == "網易雲音樂 QQ音樂", "Got: \(scParsed.lines[1].text)")

        print("8. Verifying jitter-resistant sync clock reconciliation...")
        // Case A: ±300ms Spotify API jitter -> ignored, quartz clock stays steady
        let jitter = await MainActor.run {
            PlaybackSyncEngine.reconcileClock(
                predictedProgressMs: 40_000,
                measuredProgressMs: 40_300,
                rttMs: 250,
                isSameTrackAndWasPlaying: true,
                isNowPlaying: true
            )
        }
        assert(!jitter.acceptedSample && jitter.newAnchorProgressMs == 40_000)

        // Case B: High cellular RTT spike (1800ms) -> rejected
        let spike = await MainActor.run {
            PlaybackSyncEngine.reconcileClock(
                predictedProgressMs: 40_000,
                measuredProgressMs: 41_400,
                rttMs: 1_800,
                isSameTrackAndWasPlaying: true,
                isNowPlaying: true
            )
        }
        assert(!spike.acceptedSample && spike.newAnchorProgressMs == 40_000)

        // Case C: Real 1000ms drift -> nudges smoothly by 25% (+250ms) instead of violent jump
        let drift = await MainActor.run {
            PlaybackSyncEngine.reconcileClock(
                predictedProgressMs: 40_000,
                measuredProgressMs: 41_000,
                rttMs: 180,
                isSameTrackAndWasPlaying: true,
                isNowPlaying: true
            )
        }
        assert(drift.acceptedSample && drift.newAnchorProgressMs == 40_250)

        // Case D: Manual seek (+12s) -> snaps immediately
        let seek = await MainActor.run {
            PlaybackSyncEngine.reconcileClock(
                predictedProgressMs: 40_000,
                measuredProgressMs: 52_000,
                rttMs: 180,
                isSameTrackAndWasPlaying: true,
                isNowPlaying: true
            )
        }
        assert(seek.acceptedSample && seek.newAnchorProgressMs == 52_000)

        print("9. Verifying 30-day negative caching for instrumental/no-lyrics tracks...")
        let negTempDir = FileManager.default.temporaryDirectory.appendingPathComponent("CarLyricsNegTest_\(UUID().uuidString)")
        let negStore = LocalLyricsStore(customDirectory: negTempDir)
        let instTrack = TrackInfo(id: "inst_001", title: "Midnight Piano Instrumental", artist: "Soloist", album: "Nocturne", durationMs: 180_000)
        let savedAt = Date()
        let notFound = LyricDocument(
            trackKey: instTrack.cacheKey,
            trackTitle: instTrack.title,
            artistName: instTrack.artist,
            source: .none,
            isSynced: false,
            lines: [],
            rawText: "",
            updatedAt: savedAt
        )
        await negStore.save(notFound, for: instTrack)
        // Valid on day 1 and day 29
        let day29 = savedAt.addingTimeInterval(29 * 24 * 3600)
        let hit29 = await negStore.hasValidCache(for: instTrack, now: day29)
        assert(hit29, "Expected negative cache hit on day 29")
        // Expired on day 31
        let day31 = savedAt.addingTimeInterval(31 * 24 * 3600)
        let hit31 = await negStore.hasValidCache(for: instTrack, now: day31)
        assert(!hit31, "Expected negative cache expiration on day 31")
        try? FileManager.default.removeItem(at: negTempDir)

        print("ALL CORE LOGIC CHECKS PASSED!")
    }
}
