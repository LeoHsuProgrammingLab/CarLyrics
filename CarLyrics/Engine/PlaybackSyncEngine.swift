import Foundation

@MainActor
public final class PlaybackSyncEngine: ObservableObject {
    private enum PrefKeys {
        static let globalCarPlayOffsetMs = "carlyrics.global_carplay_offset_ms.v1"
        static let autoStartOnLaunch = "carlyrics.auto_start_on_launch.v1"
        static let displayStyle = "carlyrics.display_style.v1"
    }

    // Dependencies
    public let authManager: SpotifyAuthManager
    public let liveActivityCoordinator: LiveActivityCoordinator
    public let lyricsStore: LocalLyricsStore
    private let playerClient: SpotifyPlayerClient
    private let lyricsResolver: LyricsResolver
    private let silentAudioKeeper: SilentAudioKeeper

    // Published UI State
    @Published public private(set) var isDriveModeActive: Bool = false
    @Published public private(set) var isDemoMode: Bool = false
    @Published public private(set) var currentTrack: TrackInfo?
    @Published public private(set) var currentLyrics: LyricDocument?
    @Published public private(set) var isPlaying: Bool = false
    @Published public private(set) var interpolatedProgressMs: Int = 0
    @Published public private(set) var activeLineIndex: Int = -1
    @Published public private(set) var topLineText: String = "Ready for CarPlay Drive Mode"
    @Published public private(set) var bottomLineText: String = "Connect Spotify or tap Demo Mode to preview on CarPlay"
    @Published public private(set) var activeSlot: ActiveLyricSlot = .top
    @Published public private(set) var isResolvingLyrics: Bool = false
    @Published public private(set) var statusText: String = "Idle"
    @Published public private(set) var lastNetworkRTTMs: Int = 0
    @Published public private(set) var lastSyncDriftMs: Int = 0
    @Published public private(set) var isPrecaching: Bool = false
    @Published public private(set) var precacheProgressText: String = ""
    @Published public private(set) var precacheCompletedCount: Int = 0
    @Published public private(set) var precacheTotalCount: Int = 0
    @Published public private(set) var precacheNeedsReconnect: Bool = false

    /// Global offset (in ms) applied to ALL songs to compensate for Wireless CarPlay / car stereo audio buffering.
    /// Positive = show lyrics earlier; Negative = show lyrics later.
    @Published public var globalCarPlayOffsetMs: Int {
        didSet {
            UserDefaults.standard.set(globalCarPlayOffsetMs, forKey: PrefKeys.globalCarPlayOffsetMs)
            recalculateActiveLineAndBroadcast()
        }
    }

    /// Automatically begins Drive Mode & CarPlay Live Activity as soon as CarLyrics opens (when Spotify is connected).
    @Published public var autoStartOnLaunch: Bool {
        didSet {
            UserDefaults.standard.set(autoStartOnLaunch, forKey: PrefKeys.autoStartOnLaunch)
        }
    }

    /// CarPlay lyric transition style (defaults to Move-Up Scroll).
    @Published public var displayStyle: LyricDisplayStyle {
        didSet {
            UserDefaults.standard.set(displayStyle.rawValue, forKey: PrefKeys.displayStyle)
            recalculateActiveLineAndBroadcast()
        }
    }

    // Internal Sync Anchor (PLL / Drift-Smoothed Quartz Clock)
    private var anchorProgressMs: Int = 0
    private var anchorMonotonicUptime: TimeInterval = 0
    private var hasLockedAnchorForCurrentTrack: Bool = false
    private var pollTask: Task<Void, Never>?
    private var tickTask: Task<Void, Never>?
    private var lyricsTask: Task<Void, Never>?
    private var precacheTask: Task<Void, Never>?

    public init(
        authManager: SpotifyAuthManager,
        liveActivityCoordinator: LiveActivityCoordinator,
        lyricsStore: LocalLyricsStore = LocalLyricsStore()
    ) {
        self.authManager = authManager
        self.liveActivityCoordinator = liveActivityCoordinator
        self.lyricsStore = lyricsStore
        self.playerClient = SpotifyPlayerClient(authManager: authManager)
        self.lyricsResolver = LyricsResolver(store: lyricsStore)
        self.silentAudioKeeper = SilentAudioKeeper()

        let storedGlobalOffset = UserDefaults.standard.object(forKey: PrefKeys.globalCarPlayOffsetMs) as? Int
        self.globalCarPlayOffsetMs = storedGlobalOffset ?? 0

        let storedAutoStart = UserDefaults.standard.object(forKey: PrefKeys.autoStartOnLaunch) as? Bool
        self.autoStartOnLaunch = storedAutoStart ?? true

        if let rawStyle = UserDefaults.standard.string(forKey: PrefKeys.displayStyle),
           let parsedStyle = LyricDisplayStyle(rawValue: rawStyle) {
            self.displayStyle = parsedStyle
        } else {
            self.displayStyle = .moveUpScroll
        }
    }

    /// Called when the main view appears; starts Drive Mode automatically if configured & logged in.
    public func handleAppLaunchIfNeeded() {
        if autoStartOnLaunch && authManager.isAuthenticated && !isDriveModeActive {
            startDriveMode()
        }
    }

    // MARK: - Drive Mode Lifecycle

    public func toggleDriveMode() {
        if isDriveModeActive {
            stopDriveMode()
        } else {
            startDriveMode()
        }
    }

    public func startDriveMode() {
        guard !isDriveModeActive else {
            silentAudioKeeper.ensurePlaying()
            return
        }
        isDriveModeActive = true
        silentAudioKeeper.start()

        let initialSnapshot = CarLyricsSnapshot(
            trackTitle: currentTrack?.title ?? "Waiting for Spotify…",
            artistName: currentTrack?.artist ?? "Play any song on Spotify",
            currentLine: currentTrack != nil ? topLineText : "Listening for Spotify playback…",
            nextLine: currentTrack != nil ? bottomLineText : "Lyrics will sync automatically on CarPlay",
            sourceBadge: currentLyrics?.source.shortBadge ?? "Sync",
            isSessionActive: true
        )
        liveActivityCoordinator.startSession(initialState: initialSnapshot)
        startClockAndPolling()
        statusText = isDemoMode ? "Demo Mode Active on CarPlay" : "Drive Mode Active (Background Keep-Alive On)"
    }

    public func stopDriveMode() {
        isDriveModeActive = false
        isDemoMode = false
        hasLockedAnchorForCurrentTrack = false
        pollTask?.cancel()
        pollTask = nil
        tickTask?.cancel()
        tickTask = nil
        lyricsTask?.cancel()
        lyricsTask = nil
        silentAudioKeeper.stop()
        liveActivityCoordinator.stopSession()
        statusText = "Stopped"
    }

    // MARK: - Built-in Demo Mode (Test CarPlay Immediately Without Spotify Login)

    public func toggleDemoMode() {
        if isDemoMode {
            stopDriveMode()
        } else {
            startDemoMode()
        }
    }

    public func startDemoMode() {
        let demoTrack = TrackInfo(
            id: "demo_midnight_drive",
            title: "Midnight Drive / 晴夜疾行 (Demo)",
            artist: "CarLyrics Studio",
            album: "CarPlay Live Preview",
            durationMs: 48_000
        )
        let demoLRC = """
        [00:00.50]CarPlay 2-Line Karaoke Demo Started!
        [00:04.00]Even when Spotify has no lyrics for a track…
        [00:08.00]CarLyrics searches LRCLIB, NetEase 網易雲, and QQ Music
        [00:12.50]故事的小黃花 從出生那年就飄著
        [00:17.00]童年的盪鞦韆 隨記憶一直晃到現在
        [00:21.50]Works with a Free Apple ID (7-day weekly re-sign)
        [00:26.00]Silent .mixWithOthers audio keeps syncing while locked
        [00:30.50]Swipe to your CarPlay Dashboard to view this Live Activity!
        [00:36.00]Tap +/- 0.25s anytime to fine-tune song sync offset
        [00:41.50]Demo loop complete — restarting smoothly…
        """
        let parsed = LRCParser.parse(rawText: demoLRC, fallbackDurationMs: demoTrack.durationMs)
        let demoDoc = LyricDocument(
            trackKey: demoTrack.cacheKey,
            trackTitle: demoTrack.title,
            artistName: demoTrack.artist,
            source: .demo,
            isSynced: true,
            lines: parsed.lines,
            rawText: demoLRC
        )

        isDemoMode = true
        currentTrack = demoTrack
        currentLyrics = demoDoc
        isPlaying = true
        anchorProgressMs = 0
        anchorMonotonicUptime = ProcessInfo.processInfo.systemUptime
        hasLockedAnchorForCurrentTrack = true
        interpolatedProgressMs = 0

        let pair = demoDoc.activeLinePair(at: 0, style: displayStyle)
        activeLineIndex = pair.index
        topLineText = pair.topLine
        bottomLineText = pair.bottomLine
        activeSlot = pair.activeSlot

        if !isDriveModeActive {
            startDriveMode()
        } else {
            startClockAndPolling()
        }
        statusText = "Demo Mode Active — Check CarPlay Dashboard!"
    }

    // MARK: - Timing Offset & Provider Controls

    public func adjustGlobalCarPlayOffset(by deltaMs: Int) {
        globalCarPlayOffsetMs = max(-3_000, min(3_000, globalCarPlayOffsetMs + deltaMs))
    }

    public func adjustOffset(by deltaMs: Int) {
        guard let track = currentTrack, var doc = currentLyrics else { return }
        doc.offsetMs += deltaMs
        currentLyrics = doc
        recalculateActiveLineAndBroadcast()

        Task {
            _ = await lyricsStore.updateOffset(offsetMs: doc.offsetMs, for: track)
        }
    }

    public func resetOffset() {
        guard let track = currentTrack, var doc = currentLyrics else { return }
        doc.offsetMs = 0
        currentLyrics = doc
        recalculateActiveLineAndBroadcast()

        Task {
            _ = await lyricsStore.updateOffset(offsetMs: 0, for: track)
        }
    }

    public func forceRefetchLyrics(from source: LyricSource?) {
        guard let track = currentTrack, !isDemoMode else { return }
        loadLyrics(for: track, forcedSource: source)
    }

    // MARK: - One-Tap Wi-Fi Library Pre-Cache

    public func startWiFiLibraryPrecache(isOnWiFi: Bool) {
        guard !isPrecaching else { return }
        guard authManager.isAuthenticated else {
            precacheProgressText = "Connect Spotify first."
            return
        }
        guard isOnWiFi else {
            precacheProgressText = "Connect to Wi-Fi first so pre-caching never uses cellular data."
            return
        }

        precacheNeedsReconnect = false
        isPrecaching = true
        precacheCompletedCount = 0
        precacheTotalCount = 0
        precacheProgressText = "Fetching your Recent & Saved Spotify songs…"

        precacheTask = Task { [weak self] in
            guard let self else { return }
            do {
                let tracks = try await self.playerClient.fetchLibraryTracksForPrecache(maxSaved: 100)
                guard !Task.isCancelled else { return }

                if tracks.isEmpty {
                    self.precacheProgressText = "No Recent or Saved songs found in your Spotify library."
                    self.isPrecaching = false
                    return
                }

                self.precacheTotalCount = tracks.count
                var newlyFound = 0
                var skippedCached = 0
                var noLyricsCount = 0

                for (idx, track) in tracks.enumerated() {
                    guard !Task.isCancelled else { break }

                    if await self.lyricsStore.hasValidCache(for: track) {
                        skippedCached += 1
                    } else {
                        let doc = await self.lyricsResolver.resolve(for: track, forcedSource: nil)
                        if doc.source != .none && !doc.lines.isEmpty {
                            newlyFound += 1
                        } else {
                            noLyricsCount += 1
                        }
                        // Polite pacing between external requests
                        try? await Task.sleep(nanoseconds: 180_000_000)
                    }

                    self.precacheCompletedCount = idx + 1
                    self.precacheProgressText = "Caching \(idx + 1)/\(tracks.count) • \(newlyFound) downloaded, \(skippedCached) cached, \(noLyricsCount) no lyrics"
                }

                if Task.isCancelled {
                    self.precacheProgressText = "Stopped at \(self.precacheCompletedCount)/\(tracks.count) (\(newlyFound) saved offline)."
                } else {
                    self.precacheProgressText = "Done! \(newlyFound) new lyrics saved offline, \(skippedCached) already cached, \(noLyricsCount) marked 30-day no-lyrics."
                }
            } catch let libError as SpotifyLibraryError {
                if case .missingLibraryScope = libError {
                    self.precacheNeedsReconnect = true
                }
                self.precacheProgressText = libError.localizedDescription
            } catch {
                self.precacheProgressText = "Pre-cache error: \(error.localizedDescription)"
            }
            self.isPrecaching = false
        }
    }

    public func cancelPrecache() {
        precacheTask?.cancel()
        precacheTask = nil
        isPrecaching = false
    }

    public func saveCustomLyrics(rawText: String) async {
        guard let track = currentTrack else { return }
        let parsed = LRCParser.parse(rawText: rawText, fallbackDurationMs: track.durationMs)
        let existingOffset = currentLyrics?.offsetMs ?? 0
        let customDoc = LyricDocument(
            trackKey: track.cacheKey,
            trackTitle: track.title,
            artistName: track.artist,
            source: .custom,
            isSynced: parsed.isSynced,
            lines: parsed.lines,
            rawText: rawText,
            offsetMs: existingOffset != 0 ? existingOffset : parsed.embeddedOffsetMs
        )
        await lyricsStore.save(customDoc, for: track)
        self.currentLyrics = customDoc
        recalculateActiveLineAndBroadcast()
    }

    // MARK: - Drift-Smoothed Quartz Clock (Pure Unit-Testable Function)

    /// Reconciles a noisy Spotify Web API progress poll against the smooth local quartz clock.
    /// Prevents cellular jitter & Spotify server-cache lag from making lyrics jump early/late.
    public static func reconcileClock(
        predictedProgressMs: Int,
        measuredProgressMs: Int,
        rttMs: Int,
        isSameTrackAndWasPlaying: Bool,
        isNowPlaying: Bool
    ) -> (newAnchorProgressMs: Int, driftMs: Int, acceptedSample: Bool) {
        // Always lock immediately on a new song, pause, or resume
        if !isSameTrackAndWasPlaying || !isNowPlaying {
            return (measuredProgressMs, 0, true)
        }

        let delta = measuredProgressMs - predictedProgressMs

        // Reject high-latency cellular spikes (>1.2s RTT) unless it's clearly a manual seek (>3s)
        if rttMs > 1_200 && abs(delta) < 3_000 {
            return (predictedProgressMs, delta, false)
        }

        // Deadband: ignore ±450ms Spotify API jitter completely so quartz clock stays rock-steady
        if abs(delta) <= 450 {
            return (predictedProgressMs, delta, false)
        }

        // Gentle drift nudge (25% step) for medium drift (450ms–2500ms) so lyrics never jump abruptly
        if abs(delta) < 2_500 {
            let nudge = Int((Double(delta) * 0.25).rounded())
            return (max(0, predictedProgressMs + nudge), delta, true)
        }

        // Large jump (>= 2.5s): user scrubbed / restarted track -> snap immediately
        return (measuredProgressMs, delta, true)
    }

    // MARK: - Adaptive Polling + Background-Safe 10Hz Clock

    private func startClockAndPolling() {
        tickTask?.cancel()
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.onClockTick()
                try? await Task.sleep(nanoseconds: 100_000_000) // 10 Hz monotonic tick
            }
        }

        pollTask?.cancel()
        guard !isDemoMode else { return }

        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                // Watchdog: keep background audio session alive across CarPlay route changes
                self.silentAudioKeeper.ensurePlaying()
                await self.pollSpotifyOnce()

                // Smart adaptive interval:
                // - 1.0s when idle/paused or in the final 6s of a song (fast track-change pickup)
                // - 2.5s mid-song (reduces cellular jitter & battery drain while quartz clock runs smoothly)
                let sleepNs = self.nextPollIntervalNanoseconds()
                try? await Task.sleep(nanoseconds: sleepNs)
            }
        }
    }

    private func nextPollIntervalNanoseconds() -> UInt64 {
        guard isPlaying, let track = currentTrack else {
            return 1_500_000_000
        }
        let remainingMs = track.durationMs - interpolatedProgressMs
        if remainingMs <= 6_000 || !hasLockedAnchorForCurrentTrack {
            return 1_000_000_000
        }
        return 2_500_000_000
    }

    private func pollSpotifyOnce() async {
        guard authManager.isAuthenticated else {
            statusText = "Connect Spotify in Settings (or use Demo Mode)"
            return
        }

        do {
            guard let state = try await playerClient.fetchCurrentlyPlaying() else {
                if isPlaying {
                    isPlaying = false
                    recalculateActiveLineAndBroadcast()
                }
                statusText = "No active Spotify playback detected"
                return
            }

            let trackChanged = state.track.id != currentTrack?.id
            let wasPlayingSameTrack = !trackChanged && isPlaying && hasLockedAnchorForCurrentTrack
            let predictedAtSampleMs = currentPredictedProgress(at: state.monotonicSampleUptime)

            let reconciled = Self.reconcileClock(
                predictedProgressMs: predictedAtSampleMs,
                measuredProgressMs: state.progressMs,
                rttMs: state.rttMs,
                isSameTrackAndWasPlaying: wasPlayingSameTrack,
                isNowPlaying: state.isPlaying
            )

            currentTrack = state.track
            isPlaying = state.isPlaying
            lastNetworkRTTMs = state.rttMs
            lastSyncDriftMs = reconciled.driftMs

            if reconciled.acceptedSample || trackChanged || !hasLockedAnchorForCurrentTrack {
                anchorProgressMs = reconciled.newAnchorProgressMs
                anchorMonotonicUptime = state.monotonicSampleUptime
                hasLockedAnchorForCurrentTrack = true
            }

            statusText = state.isPlaying
                ? "Synced (\(state.rttMs)ms RTT)"
                : "Spotify Paused"

            if trackChanged {
                activeLineIndex = -1
                topLineText = "Loading lyrics for \(state.track.cleanedTitle)…"
                bottomLineText = state.track.artist
                activeSlot = .top
                recalculateActiveLineAndBroadcast()
                loadLyrics(for: state.track, forcedSource: nil)
            } else {
                recalculateActiveLineAndBroadcast()
            }
        } catch {
            // Keep smooth quartz clock running during temporary tunnel/cellular drop!
            statusText = "Offline hold (retrying Spotify…)"
        }
    }

    private func currentPredictedProgress(at uptime: TimeInterval) -> Int {
        guard let track = currentTrack else { return 0 }
        guard isPlaying, hasLockedAnchorForCurrentTrack else { return anchorProgressMs }
        let elapsedMs = Int((uptime - anchorMonotonicUptime) * 1000.0)
        return min(track.durationMs, max(0, anchorProgressMs + elapsedMs))
    }

    private func loadLyrics(for track: TrackInfo, forcedSource: LyricSource?) {
        lyricsTask?.cancel()
        isResolvingLyrics = true
        lyricsTask = Task { [weak self] in
            guard let self else { return }
            let doc = await self.lyricsResolver.resolve(for: track, forcedSource: forcedSource)
            guard !Task.isCancelled, self.currentTrack?.id == track.id else { return }
            self.currentLyrics = doc
            self.isResolvingLyrics = false
            self.recalculateActiveLineAndBroadcast()
        }
    }

    private func onClockTick() {
        guard let track = currentTrack else { return }

        if isPlaying {
            let elapsedMs = Int((ProcessInfo.processInfo.systemUptime - anchorMonotonicUptime) * 1000.0)
            var nextProgress = anchorProgressMs + max(0, elapsedMs)

            if isDemoMode && nextProgress >= track.durationMs {
                anchorProgressMs = 0
                anchorMonotonicUptime = ProcessInfo.processInfo.systemUptime
                nextProgress = 0
            }

            interpolatedProgressMs = min(track.durationMs, max(0, nextProgress))
        } else {
            interpolatedProgressMs = anchorProgressMs
        }

        recalculateActiveLineAndBroadcast()
    }

    private func recalculateActiveLineAndBroadcast() {
        guard let track = currentTrack else { return }

        if let doc = currentLyrics {
            // Combine local quartz clock + Global CarPlay Bluetooth/stereo offset + per-song offset
            let displayPositionMs = max(0, interpolatedProgressMs + globalCarPlayOffsetMs)
            let pair = doc.activeLinePair(at: displayPositionMs, style: displayStyle)
            activeLineIndex = pair.index
            topLineText = pair.topLine
            bottomLineText = pair.bottomLine
            activeSlot = pair.activeSlot

            if isDriveModeActive {
                liveActivityCoordinator.pushLineUpdate(
                    trackTitle: track.cleanedTitle,
                    artistName: track.primaryArtist,
                    topLine: pair.topLine,
                    bottomLine: pair.bottomLine,
                    activeSlot: pair.activeSlot,
                    activeLineText: pair.activeLineText,
                    sourceBadge: doc.source.shortBadge,
                    isPlaying: isPlaying,
                    lineIndex: max(0, pair.index),
                    totalLines: max(1, doc.lines.count)
                )
            }
        } else if isDriveModeActive {
            let statusLine = isResolvingLyrics ? "Searching LRCLIB / NetEase / QQ…" : "Waiting for lyrics…"
            liveActivityCoordinator.pushLineUpdate(
                trackTitle: track.cleanedTitle,
                artistName: track.primaryArtist,
                topLine: statusLine,
                bottomLine: track.primaryArtist,
                activeSlot: .top,
                activeLineText: statusLine,
                sourceBadge: "Search",
                isPlaying: isPlaying,
                lineIndex: 0,
                totalLines: 1
            )
        }
    }
}
