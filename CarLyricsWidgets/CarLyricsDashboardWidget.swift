import WidgetKit
import SwiftUI

struct CarLyricsWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: CarLyricsSnapshot
}

struct CarLyricsWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> CarLyricsWidgetEntry {
        CarLyricsWidgetEntry(date: Date(), snapshot: .placeholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (CarLyricsWidgetEntry) -> Void) {
        completion(CarLyricsWidgetEntry(date: Date(), snapshot: SharedSnapshotStore.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<CarLyricsWidgetEntry>) -> Void) {
        let entry = CarLyricsWidgetEntry(date: Date(), snapshot: SharedSnapshotStore.load())
        let nextRefresh = Date().addingTimeInterval(900) // Respects WidgetKit's 15-min refresh budget
        completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
    }
}

/// `.systemSmall` widget eligible for CarPlay's Widget Stack (`Settings > General > CarPlay > [Car] > Widgets`).
/// Tapping launches `carlyrics://start` to start the real-time Live Activity session.
struct CarLyricsDashboardWidget: Widget {
    let kind: String = "CarLyricsDashboardWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: CarLyricsWidgetProvider()) { entry in
            CarLyricsDashboardWidgetView(entry: entry)
                .containerBackground(for: .widget) {
                    LinearGradient(
                        colors: [
                            Color(red: 0.06, green: 0.08, blue: 0.12),
                            Color(red: 0.09, green: 0.14, blue: 0.16)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }
        }
        .configurationDisplayName("CarLyrics")
        .description("Quick-launch CarPlay Drive Mode and view active Spotify song status.")
        .supportedFamilies([.systemSmall])
        .contentMarginsDisabled()
    }
}

private struct CarLyricsDashboardWidgetView: View {
    let entry: CarLyricsWidgetEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: entry.snapshot.isSessionActive ? "music.mic.circle.fill" : "car.circle.fill")
                    .foregroundStyle(.green)
                    .font(.subheadline)
                Text("CarLyrics")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white.opacity(0.9))
                Spacer()
            }

            Spacer(minLength: 2)

            Text(entry.snapshot.currentLine)
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(2)
                .minimumScaleFactor(0.8)

            Text(entry.snapshot.nextLine)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.62))
                .lineLimit(2)

            Spacer(minLength: 2)

            HStack {
                Text(entry.snapshot.trackTitle)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.green)
                    .lineLimit(1)
                Spacer()
            }
        }
        .padding(12)
        .widgetURL(URL(string: "carlyrics://start"))
    }
}
