import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var authManager: SpotifyAuthManager
    @EnvironmentObject private var liveActivityCoordinator: LiveActivityCoordinator
    @EnvironmentObject private var syncEngine: PlaybackSyncEngine

    @State private var showingFullLyrics = false
    @State private var showingCustomEditor = false
    @State private var showingSettings = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    statusHeaderCard
                    carPlayPreviewCard
                    driveControlsSection

                    if syncEngine.currentTrack != nil {
                        timingOffsetCard
                        lyricSourceActionsCard
                    }

                    carPlayQuickTipsCard

                    Text(ProvisioningStamp.current.compactFooterText)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(red: 0.04, green: 0.05, blue: 0.08).ignoresSafeArea())
            .navigationTitle("CarLyrics")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingSettings = true
                    } label: {
                        Label("Settings", systemImage: "gearshape.fill")
                    }
                }
            }
            .sheet(isPresented: $showingFullLyrics) {
                LyricsFullListView()
                    .environmentObject(syncEngine)
            }
            .sheet(isPresented: $showingCustomEditor) {
                CustomLyricsEditorView()
                    .environmentObject(syncEngine)
            }
            .sheet(isPresented: $showingSettings) {
                SettingsView()
                    .environmentObject(authManager)
                    .environmentObject(syncEngine)
            }
        }
    }

    // MARK: - Sections

    private var statusHeaderCard: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(syncEngine.isDriveModeActive ? Color.green : Color.gray)
                .frame(width: 10, height: 10)

            VStack(alignment: .leading, spacing: 2) {
                Text(syncEngine.statusText)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                if let banner = liveActivityCoordinator.statusBanner {
                    Text(banner)
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else {
                    Text(authManager.isAuthenticated ? "Spotify PKCE Connected" : "Spotify not connected yet — tap Gear or try Demo Mode")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            if !authManager.isAuthenticated {
                Button("Setup") {
                    showingSettings = true
                }
                .font(.caption.weight(.bold))
                .buttonStyle(.borderedProminent)
                .tint(.green)
            } else if syncEngine.isDriveModeActive && !syncEngine.isDemoMode {
                Button {
                    syncEngine.manualSyncNow()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption.weight(.bold))
                }
                .buttonStyle(.bordered)
                .tint(.green)
            }
        }
        .padding(14)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
    }

    /// Mirrors what renders on the iOS 26+ CarPlay Dashboard Live Activity tile.
    private var carPlayPreviewCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("CARPLAY 2-LINE KARAOKE PREVIEW", systemImage: "car.fill")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.green)

                Spacer()

                if let doc = syncEngine.currentLyrics {
                    Text(doc.isSynced ? "\(doc.source.rawValue) • Synced" : "\(doc.source.rawValue) • Est.")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.green.opacity(0.2), in: Capsule())
                        .foregroundStyle(.green)
                }
            }

            if let track = syncEngine.currentTrack {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title)
                            .font(.headline)
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(track.artist)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.68))
                            .lineLimit(1)
                    }
                    Spacer()
                    Text(formatTime(ms: syncEngine.interpolatedProgressMs))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.6))
                }
            }

            Divider()
                .overlay(Color.white.opacity(0.12))

            // 2-Line Karaoke Box (defaults to Move-Up Scroll; supports KTV Alternating & Single Line)
            VStack(alignment: .leading, spacing: 12) {
                ktvPreviewRow(
                    text: syncEngine.topLineText,
                    isActive: syncEngine.activeSlot == .top
                )
                if !syncEngine.bottomLineText.isEmpty {
                    ktvPreviewRow(
                        text: syncEngine.bottomLineText,
                        isActive: syncEngine.activeSlot == .bottom
                    )
                }
            }
            .padding(.vertical, 8)
        }
        .padding(18)
        .background(
            LinearGradient(
                colors: [
                    Color(red: 0.08, green: 0.11, blue: 0.17),
                    Color(red: 0.06, green: 0.08, blue: 0.12)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 22)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22)
                .stroke(syncEngine.isDriveModeActive ? Color.green.opacity(0.55) : Color.white.opacity(0.1), lineWidth: 1.5)
        )
    }

    private var driveControlsSection: some View {
        VStack(spacing: 10) {
            Button {
                syncEngine.toggleDriveMode()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: syncEngine.isDriveModeActive ? "stop.circle.fill" : "play.circle.fill")
                        .font(.title3)
                    Text(syncEngine.isDriveModeActive ? "Stop CarPlay Drive Mode" : "Start CarPlay Drive Mode")
                        .font(.headline)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
            }
            .buttonStyle(.borderedProminent)
            .tint(syncEngine.isDriveModeActive ? Color.red : Color.green)

            HStack(spacing: 10) {
                Button {
                    syncEngine.toggleDemoMode()
                } label: {
                    Label(
                        syncEngine.isDemoMode ? "Stop Demo" : "Test Demo on CarPlay",
                        systemImage: "sparkles"
                    )
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                }
                .buttonStyle(.bordered)
                .tint(.cyan)

                if syncEngine.currentTrack != nil {
                    Button {
                        showingFullLyrics = true
                    } label: {
                        Label("Full Lyrics", systemImage: "music.note.list")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    private var timingOffsetCard: some View {
        let offsetSec = Double(syncEngine.currentLyrics?.offsetMs ?? 0) / 1000.0
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Song Sync Offset", systemImage: "timer")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(String(format: "%+.2fs", offsetSec))
                    .font(.subheadline.monospacedDigit().weight(.bold))
                    .foregroundStyle(offsetSec == 0 ? Color.secondary : Color.green)
            }

            HStack(spacing: 8) {
                offsetButton(title: "-0.5s", deltaMs: -500)
                offsetButton(title: "-0.25s", deltaMs: -250)
                Button("Reset") {
                    syncEngine.resetOffset()
                }
                .font(.caption.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                offsetButton(title: "+0.25s", deltaMs: 250)
                offsetButton(title: "+0.5s", deltaMs: 500)
            }
        }
        .padding(14)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
    }

    private func offsetButton(title: String, deltaMs: Int) -> some View {
        Button(title) {
            syncEngine.adjustOffset(by: deltaMs)
        }
        .font(.caption.monospacedDigit().weight(.semibold))
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
        .foregroundStyle(.white)
    }

    private var lyricSourceActionsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Missing or Wrong Lyrics Version?")
                .font(.subheadline.weight(.semibold))

            HStack(spacing: 8) {
                Menu {
                    Button("Auto Fallback (LRCLIB -> NetEase -> QQ)") {
                        syncEngine.forceRefetchLyrics(from: nil)
                    }
                    Divider()
                    Button("Force LRCLIB") {
                        syncEngine.forceRefetchLyrics(from: .lrclib)
                    }
                    Button("Force NetEase (網易雲)") {
                        syncEngine.forceRefetchLyrics(from: .netease)
                    }
                    Button("Force QQ Music (QQ音樂)") {
                        syncEngine.forceRefetchLyrics(from: .qqMusic)
                    }
                } label: {
                    Label("Switch Provider", systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                }

                Button {
                    showingCustomEditor = true
                } label: {
                    Label("Custom / Tap-Sync", systemImage: "square.and.pencil")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Color.green.opacity(0.2), in: RoundedRectangle(cornerRadius: 12))
                        .foregroundStyle(.green)
                }
            }
        }
        .padding(14)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
    }

    private var carPlayQuickTipsCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Hands-Free CarPlay Tip (iOS 26+)", systemImage: "bolt.car.fill")
                .font(.caption.weight(.bold))
                .foregroundStyle(.cyan)

            Text("1. Start Drive Mode before locking your phone (or automate `carlyrics://start` in Apple Shortcuts -> When CarPlay Connects).\n2. On your car screen, open the CarPlay Dashboard — your live 2-line karaoke tile updates automatically across every song!")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 16))
    }

    private func ktvPreviewRow(text: String, isActive: Bool) -> some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 2)
                .fill(isActive ? Color.green : Color.clear)
                .frame(width: 4, height: isActive ? 24 : 18)

            Text(text.isEmpty ? " " : text)
                .font(.system(size: isActive ? 21 : 16, weight: isActive ? .bold : .medium, design: .rounded))
                .foregroundStyle(isActive ? Color.white : Color(red: 0.68, green: 0.78, blue: 0.92).opacity(0.62))
                .frame(maxWidth: .infinity, alignment: .leading)
                .animation(.easeInOut(duration: 0.16), value: isActive)
        }
    }

    private func formatTime(ms: Int) -> String {
        let totalSec = max(0, ms / 1000)
        return String(format: "%d:%02d", totalSec / 60, totalSec % 60)
    }
}
