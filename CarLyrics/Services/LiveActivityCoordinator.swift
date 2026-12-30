import Foundation
#if canImport(ActivityKit) && os(iOS)
import ActivityKit
#endif
#if canImport(WidgetKit)
import WidgetKit
#endif

@MainActor
public final class LiveActivityCoordinator: ObservableObject {
    @Published public private(set) var isActivityRunning: Bool = false
    @Published public var statusBanner: String?

    #if canImport(ActivityKit) && os(iOS)
    private var currentActivity: Activity<CarLyricsAttributes>?
    private var lastSentState: CarLyricsAttributes.ContentState?
    #endif
    private var lastUpdateUptime: TimeInterval = 0
    private var lastSnapshotTrackTitle: String = ""
    private var lastSavedSnapshot: CarLyricsSnapshot?

    public init() {
        #if canImport(ActivityKit) && os(iOS)
        // Re-attach cleanly if an active Live Activity already exists from earlier in the drive
        if let existing = Activity<CarLyricsAttributes>.activities.first(where: { $0.activityState == .active }) {
            self.currentActivity = existing
            self.isActivityRunning = true
        }
        #endif
    }

    /// Must be triggered while app is in the foreground (or via CarPlay Shortcuts automation).
    /// Once started, a single Live Activity seamlessly updates across unlimited consecutive songs in the background.
    public func startSession(initialState: CarLyricsSnapshot) {
        saveSnapshotIfChanged(initialState, forceWidgetReload: true)

        #if canImport(ActivityKit) && os(iOS)
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            statusBanner = "Enable Live Activities for CarLyrics in iPhone Settings."
            return
        }

        // Reuse an already-active Live Activity if one exists
        if currentActivity == nil || currentActivity?.activityState != .active {
            currentActivity = Activity<CarLyricsAttributes>.activities.first(where: { $0.activityState == .active })
        }

        // Snapshot ONLY pre-existing stale activities BEFORE requesting a new one,
        // so the cleanup Task can never kill the newly created Live Activity!
        let preExistingActiveID = currentActivity?.id
        let staleActivities = Activity<CarLyricsAttributes>.activities.filter { $0.id != preExistingActiveID }
        if !staleActivities.isEmpty {
            Task {
                for stale in staleActivities {
                    await stale.end(nil, dismissalPolicy: .immediate)
                }
            }
        }

        let state = CarLyricsAttributes.ContentState(
            trackTitle: initialState.trackTitle,
            artistName: initialState.artistName,
            topLine: initialState.currentLine,
            bottomLine: initialState.nextLine,
            activeSlot: .top,
            activeLineText: initialState.currentLine,
            sourceBadge: initialState.sourceBadge,
            isPlaying: initialState.isSessionActive,
            lineIndex: 0,
            totalLines: 1
        ).sanitized()

        if let currentActivity, currentActivity.activityState == .active {
            lastSentState = state
            Task {
                await currentActivity.update(
                    ActivityContent(state: state, staleDate: Date().addingTimeInterval(600))
                )
            }
            isActivityRunning = true
            statusBanner = nil
            return
        }

        do {
            let attributes = CarLyricsAttributes(sessionTitle: "CarLyrics Drive Mode")
            let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(600))
            let activity = try Activity.request(
                attributes: attributes,
                content: content,
                pushType: nil
            )
            self.currentActivity = activity
            self.lastSentState = state
            self.isActivityRunning = true
            self.statusBanner = nil
        } catch {
            self.statusBanner = "Could not start Live Activity: \(error.localizedDescription)"
        }
        #else
        isActivityRunning = true
        #endif
    }

    /// Updates the CarPlay Live Activity ONLY when the active lyric line, track, or play state actually changes.
    /// Deduplicates BEFORE writing UserDefaults or calling ActivityKit to minimize background CPU usage.
    public func pushLineUpdate(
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
        #if canImport(ActivityKit) && os(iOS)
        let nextState = CarLyricsAttributes.ContentState(
            trackTitle: trackTitle,
            artistName: artistName,
            topLine: topLine,
            bottomLine: bottomLine,
            activeSlot: activeSlot,
            activeLineText: activeLineText,
            sourceBadge: sourceBadge,
            isPlaying: isPlaying,
            lineIndex: lineIndex,
            totalLines: totalLines
        ).sanitized()

        // Fast-path exit: do ZERO disk writes or XPC work if the visible line hasn't changed!
        guard nextState != lastSentState else { return }

        let now = ProcessInfo.processInfo.systemUptime
        let trackChanged = nextState.trackTitle != lastSentState?.trackTitle
        if !trackChanged && (now - lastUpdateUptime) < 0.25 {
            return
        }

        lastSentState = nextState
        lastUpdateUptime = now

        let snapshot = CarLyricsSnapshot(
            trackTitle: nextState.trackTitle,
            artistName: nextState.artistName,
            currentLine: nextState.topLine,
            nextLine: nextState.bottomLine,
            sourceBadge: nextState.sourceBadge,
            isSessionActive: true
        )
        saveSnapshotIfChanged(snapshot, forceWidgetReload: false)

        if currentActivity == nil || currentActivity?.activityState != .active {
            currentActivity = Activity<CarLyricsAttributes>.activities.first(where: { $0.activityState == .active })
        }

        if let activity = currentActivity {
            Task {
                await activity.update(
                    ActivityContent(state: nextState, staleDate: Date().addingTimeInterval(600))
                )
            }
        }
        #else
        let snapshot = CarLyricsSnapshot(
            trackTitle: trackTitle,
            artistName: artistName,
            currentLine: topLine,
            nextLine: bottomLine,
            sourceBadge: sourceBadge,
            isSessionActive: true
        )
        saveSnapshotIfChanged(snapshot, forceWidgetReload: false)
        #endif
    }

    public func stopSession() {
        saveSnapshotIfChanged(.placeholder, forceWidgetReload: true)

        #if canImport(ActivityKit) && os(iOS)
        let activitiesToEnd = Activity<CarLyricsAttributes>.activities
        currentActivity = nil
        lastSentState = nil
        isActivityRunning = false

        Task {
            for activity in activitiesToEnd {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
        #else
        isActivityRunning = false
        #endif
    }

    private func saveSnapshotIfChanged(_ snapshot: CarLyricsSnapshot, forceWidgetReload: Bool) {
        if lastSavedSnapshot?.trackTitle == snapshot.trackTitle,
           lastSavedSnapshot?.currentLine == snapshot.currentLine,
           lastSavedSnapshot?.nextLine == snapshot.nextLine,
           lastSavedSnapshot?.isSessionActive == snapshot.isSessionActive,
           !forceWidgetReload {
            return
        }
        lastSavedSnapshot = snapshot
        SharedSnapshotStore.save(snapshot)
        reloadWidgetIfNeeded(trackTitle: snapshot.trackTitle, force: forceWidgetReload)
    }

    private func reloadWidgetIfNeeded(trackTitle: String, force: Bool) {
        guard force || trackTitle != lastSnapshotTrackTitle else { return }
        lastSnapshotTrackTitle = trackTitle
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadTimelines(ofKind: "CarLyricsDashboardWidget")
        #endif
    }
}
