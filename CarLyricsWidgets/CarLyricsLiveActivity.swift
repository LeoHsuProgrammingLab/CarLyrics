import ActivityKit
import WidgetKit
import SwiftUI

struct CarLyricsLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CarLyricsAttributes.self) { context in
            CarLyricsLiveActivityAdaptiveView(state: context.state)
                .activityBackgroundTint(Color(red: 0.06, green: 0.07, blue: 0.10))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 5) {
                        Image(systemName: context.state.isPlaying ? "waveform" : "pause.fill")
                            .foregroundStyle(.green)
                            .font(.caption.bold())
                        Text(context.state.trackTitle)
                            .font(.caption.bold())
                            .lineLimit(1)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.state.sourceBadge)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.green.opacity(0.22), in: Capsule())
                        .foregroundStyle(.green)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 5) {
                        KTVLyricRow(
                            text: context.state.topLine,
                            isActive: context.state.activeSlot == .top,
                            activeSize: 15,
                            inactiveSize: 13
                        )
                        KTVLyricRow(
                            text: context.state.bottomLine,
                            isActive: context.state.activeSlot == .bottom,
                            activeSize: 15,
                            inactiveSize: 13
                        )
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 2)
                }
            } compactLeading: {
                Image(systemName: context.state.isPlaying ? "music.mic" : "pause.circle")
                    .foregroundStyle(.green)
            } compactTrailing: {
                Text(context.state.activeLineText)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .frame(maxWidth: 120)
            } minimal: {
                Image(systemName: "music.mic")
                    .foregroundStyle(.green)
            }
            .widgetURL(URL(string: "carlyrics://open"))
        }
        .supplementalActivityFamilies([.small, .medium])
    }
}

private struct CarLyricsLiveActivityAdaptiveView: View {
    @Environment(\.activityFamily) private var activityFamily
    let state: CarLyricsAttributes.ContentState

    var body: some View {
        switch activityFamily {
        case .small:
            CarPlayCompactKaraokeView(state: state)
        case .medium:
            LockScreenKaraokeView(state: state)
        @unknown default:
            LockScreenKaraokeView(state: state)
        }
    }
}

/// Fixed-slot KTV lyric row: keeps identical horizontal alignment whether active or previewing,
/// so the upcoming line lights up in place without ever shifting across the screen.
private struct KTVLyricRow: View {
    let text: String
    let isActive: Bool
    let activeSize: CGFloat
    let inactiveSize: CGFloat

    var body: some View {
        HStack(spacing: 7) {
            RoundedRectangle(cornerRadius: 2)
                .fill(isActive ? Color.green : Color.clear)
                .frame(width: 3, height: isActive ? 18 : 14)

            Text(text.isEmpty ? " " : text)
                .font(.system(size: isActive ? activeSize : inactiveSize, weight: isActive ? .bold : .medium, design: .rounded))
                .foregroundStyle(isActive ? Color.white : Color(red: 0.68, green: 0.78, blue: 0.92).opacity(0.62))
                .lineLimit(2)
                .minimumScaleFactor(0.76)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// High-contrast KTV alternating 2-line layout engineered for the iOS 26+ CarPlay Dashboard tile (`.small`).
private struct CarPlayCompactKaraokeView: View {
    let state: CarLyricsAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Circle()
                    .fill(state.isPlaying ? Color.green : Color.orange)
                    .frame(width: 7, height: 7)

                Text(state.trackTitle)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.78))
                    .lineLimit(1)

                Spacer(minLength: 4)

                Text(state.sourceBadge)
                    .font(.system(size: 9, weight: .bold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Color.green.opacity(0.25), in: Capsule())
                    .foregroundStyle(.green)
            }

            Spacer(minLength: 1)

            // Fixed Slot 1 (Top)
            KTVLyricRow(
                text: state.topLine,
                isActive: state.activeSlot == .top,
                activeSize: state.bottomLine.isEmpty ? 17 : 15.5,
                inactiveSize: 13
            )

            // Fixed Slot 2 (Bottom) — hidden in Single Line mode
            if !state.bottomLine.isEmpty {
                KTVLyricRow(
                    text: state.bottomLine,
                    isActive: state.activeSlot == .bottom,
                    activeSize: 15.5,
                    inactiveSize: 13
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
}

/// Expanded KTV alternating 2-line layout for iPhone Lock Screen & StandBy (`.medium`).
private struct LockScreenKaraokeView: View {
    let state: CarLyricsAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: state.isPlaying ? "music.mic.circle.fill" : "pause.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.green)

                VStack(alignment: .leading, spacing: 1) {
                    Text(state.trackTitle)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(state.artistName)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(1)
                }

                Spacer()

                Text(state.sourceBadge)
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.green.opacity(0.22), in: Capsule())
                    .foregroundStyle(.green)
            }

            Divider()
                .overlay(Color.white.opacity(0.14))

            VStack(alignment: .leading, spacing: 8) {
                KTVLyricRow(
                    text: state.topLine,
                    isActive: state.activeSlot == .top,
                    activeSize: state.bottomLine.isEmpty ? 20 : 18,
                    inactiveSize: 14.5
                )

                if !state.bottomLine.isEmpty {
                    KTVLyricRow(
                        text: state.bottomLine,
                        isActive: state.activeSlot == .bottom,
                        activeSize: 18,
                        inactiveSize: 14.5
                    )
                }
            }
        }
        .padding(14)
    }
}
