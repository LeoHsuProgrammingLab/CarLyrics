import Foundation
#if canImport(AppIntents) && os(iOS)
import AppIntents

public extension Notification.Name {
    static let carLyricsStartDriveMode = Notification.Name("carlyrics.intent.startDriveMode")
    static let carLyricsStopDriveMode = Notification.Name("carlyrics.intent.stopDriveMode")
}

/// Exposes "Start CarPlay Lyrics" directly inside Apple Shortcuts & CarPlay Automations!
@available(iOS 16.0, *)
public struct StartCarLyricsIntent: AppIntent {
    public static var title: LocalizedStringResource = "Start CarPlay Lyrics"
    public static var description = IntentDescription(
        "Starts CarLyrics Drive Mode, background keep-alive, and the CarPlay 2-line karaoke Live Activity."
    )
    public static var openAppWhenRun: Bool = true

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        NotificationCenter.default.post(name: .carLyricsStartDriveMode, object: nil)
        return .result()
    }
}

@available(iOS 16.0, *)
public struct StopCarLyricsIntent: AppIntent {
    public static var title: LocalizedStringResource = "Stop CarPlay Lyrics"
    public static var description = IntentDescription(
        "Stops CarLyrics Drive Mode and ends the CarPlay Live Activity."
    )
    public static var openAppWhenRun: Bool = false

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        NotificationCenter.default.post(name: .carLyricsStopDriveMode, object: nil)
        return .result()
    }
}

@available(iOS 16.0, *)
public struct CarLyricsShortcutsProvider: AppShortcutsProvider {
    public static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartCarLyricsIntent(),
            phrases: [
                "Start \(.applicationName)",
                "Start CarPlay lyrics in \(.applicationName)"
            ],
            shortTitle: "Start CarPlay Lyrics",
            systemImageName: "car.fill"
        )
        AppShortcut(
            intent: StopCarLyricsIntent(),
            phrases: [
                "Stop \(.applicationName)"
            ],
            shortTitle: "Stop CarPlay Lyrics",
            systemImageName: "stop.circle"
        )
    }
}
#endif
