import SwiftUI

@main
struct CarLyricsApp: App {
    @StateObject private var authManager: SpotifyAuthManager
    @StateObject private var liveActivityCoordinator: LiveActivityCoordinator
    @StateObject private var syncEngine: PlaybackSyncEngine

    init() {
        let auth = SpotifyAuthManager()
        let coordinator = LiveActivityCoordinator()
        let engine = PlaybackSyncEngine(
            authManager: auth,
            liveActivityCoordinator: coordinator
        )
        _authManager = StateObject(wrappedValue: auth)
        _liveActivityCoordinator = StateObject(wrappedValue: coordinator)
        _syncEngine = StateObject(wrappedValue: engine)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(authManager)
                .environmentObject(liveActivityCoordinator)
                .environmentObject(syncEngine)
                .preferredColorScheme(.dark)
                .onAppear {
                    syncEngine.handleAppLaunchIfNeeded()
                }
                .onOpenURL { url in
                    handleIncomingURL(url)
                }
                #if canImport(AppIntents) && os(iOS)
                .onReceive(NotificationCenter.default.publisher(for: .carLyricsStartDriveMode)) { _ in
                    syncEngine.startDriveMode()
                }
                .onReceive(NotificationCenter.default.publisher(for: .carLyricsStopDriveMode)) { _ in
                    syncEngine.stopDriveMode()
                }
                #endif
        }
    }

    /// Supports:
    /// - `carlyrics://callback?code=...` (Spotify OAuth PKCE redirect)
    /// - `carlyrics://start` (Widget tap or Shortcuts CarPlay automation)
    /// - `carlyrics://stop` (Shortcuts CarPlay disconnect automation)
    /// - `carlyrics://demo` (Launch instant CarPlay demo preview)
    private func handleIncomingURL(_ url: URL) {
        guard url.scheme?.lowercased() == "carlyrics" else { return }
        switch url.host?.lowercased() {
        case "callback":
            Task {
                await authManager.handleCallbackURL(url)
            }
        case "start":
            syncEngine.startDriveMode()
        case "stop":
            syncEngine.stopDriveMode()
        case "demo":
            syncEngine.startDemoMode()
        default:
            break
        }
    }
}
