import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct SettingsView: View {
    @EnvironmentObject private var authManager: SpotifyAuthManager
    @EnvironmentObject private var syncEngine: PlaybackSyncEngine
    @Environment(\.dismiss) private var dismiss

    @StateObject private var wifiMonitor = WiFiMonitor()
    @State private var cachedDocs: [LyricDocument] = []
    @State private var copiedRedirect = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Spotify Client ID (Free Developer App)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        TextField("Paste 32-character Spotify Client ID", text: $authManager.clientID)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.system(.subheadline, design: .monospaced))
                            .padding(10)
                            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                    }
                    .padding(.vertical, 4)

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Redirect URI")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(SpotifyAuthManager.redirectURI)
                                .font(.system(.footnote, design: .monospaced))
                        }
                        Spacer()
                        Button(copiedRedirect ? "Copied!" : "Copy") {
                            #if canImport(UIKit)
                            UIPasteboard.general.string = SpotifyAuthManager.redirectURI
                            #endif
                            copiedRedirect = true
                        }
                        .buttonStyle(.bordered)
                        .font(.caption.weight(.semibold))
                    }

                    if let err = authManager.authErrorMessage {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    if authManager.isAuthenticated {
                        HStack {
                            Label("Connected via PKCE", systemImage: "checkmark.seal.fill")
                                .foregroundStyle(.green)
                            Spacer()
                            Button("Disconnect", role: .destructive) {
                                authManager.logout()
                            }
                            .font(.subheadline)
                        }
                    } else {
                        Button {
                            authManager.startPKCELogin()
                        } label: {
                            HStack {
                                Spacer()
                                if authManager.isAuthorizing {
                                    ProgressView()
                                        .padding(.trailing, 6)
                                }
                                Text("Connect Spotify Account")
                                    .fontWeight(.bold)
                                Spacer()
                            }
                        }
                        .tint(.green)
                    }
                } header: {
                    Text("1. Spotify Web API (No Server / No Secret)")
                } footer: {
                    Text("Create a free app at developer.spotify.com/dashboard, add `carlyrics://callback` under Redirect URIs, and paste your Client ID above.")
                }

                Section {
                    Picker("Lyric Transition Style", selection: $syncEngine.displayStyle) {
                        ForEach(LyricDisplayStyle.allCases, id: \.self) { style in
                            Text(style.rawValue).tag(style)
                        }
                    }

                    Toggle("Auto-Start Drive Mode on Open", isOn: $syncEngine.autoStartOnLaunch)

                    BackgroundLocationStatusRow(locationKeeper: syncEngine.locationKeeper)

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("CarPlay Lead-In Offset")
                                .font(.subheadline)
                            Spacer()
                            Text(String(format: "%+.2fs", Double(syncEngine.globalCarPlayOffsetMs) / 1000.0))
                                .font(.subheadline.monospacedDigit().weight(.bold))
                                .foregroundStyle(.green)
                        }
                        HStack(spacing: 6) {
                            Button("-0.5s") { syncEngine.adjustGlobalCarPlayOffset(by: -500) }
                            Button("-0.2s") { syncEngine.adjustGlobalCarPlayOffset(by: -200) }
                            Button("+1.0s") { syncEngine.globalCarPlayOffsetMs = PlaybackSyncEngine.defaultGlobalLeadInMs }
                            Button("+0.2s") { syncEngine.adjustGlobalCarPlayOffset(by: 200) }
                            Button("+0.5s") { syncEngine.adjustGlobalCarPlayOffset(by: 500) }
                        }
                        .buttonStyle(.bordered)
                        .font(.caption.monospacedDigit().weight(.semibold))
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("2. Sync & Background Tuning")
                } footer: {
                    Text("Defaults to +1.00s early so lyrics appear right before the singer starts each line on CarPlay. Tap +0.2s / +0.5s if lines still feel late, or -0.2s / -0.5s if they appear too early. Per-song offsets stay separate on the main screen.")
                }

                Section("3. CarPlay & Hands-Free Setup (iOS 26+)") {
                    Label("Allow Live Activities for CarLyrics in iPhone Settings", systemImage: "1.circle.fill")
                        .font(.subheadline)
                    Label("Optional Widget: iPhone Settings > General > CarPlay > [Your Car] > Widgets > Add CarLyrics", systemImage: "2.circle.fill")
                        .font(.subheadline)
                    Label("Hands-Free Auto-Start: Apple Shortcuts > Automation > CarPlay Connects (Run Immediately) > Search 'CarLyrics' > Start CarPlay Lyrics", systemImage: "3.circle.fill")
                        .font(.subheadline)
                    Label("Weekly Re-Sign (Free Apple ID): Plug in or wirelessly press Cmd+R in Xcode (or use SideStore for automatic 7-day refresh on iPhone)", systemImage: "4.circle.fill")
                        .font(.subheadline)
                }

                Section {
                    HStack {
                        Label(
                            wifiMonitor.isOnWiFi ? "Wi-Fi Connected" : "On Cellular (Switch to Wi-Fi)",
                            systemImage: wifiMonitor.isOnWiFi ? "wifi" : "antenna.radiowaves.left.and.right"
                        )
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(wifiMonitor.isOnWiFi ? Color.green : Color.orange)
                        Spacer()
                        Text("\(cachedDocs.filter { $0.source != .none }.count) lyrics • \(cachedDocs.filter { $0.source == .none }.count) no-lyrics")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    if syncEngine.isPrecaching {
                        VStack(alignment: .leading, spacing: 8) {
                            if syncEngine.precacheTotalCount > 0 {
                                ProgressView(
                                    value: Double(syncEngine.precacheCompletedCount),
                                    total: Double(syncEngine.precacheTotalCount)
                                )
                                .tint(.green)
                            } else {
                                ProgressView()
                            }
                            Text(syncEngine.precacheProgressText)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button("Cancel Pre-Cache", role: .destructive) {
                                syncEngine.cancelPrecache()
                            }
                            .font(.caption.weight(.semibold))
                        }
                        .padding(.vertical, 4)
                    } else {
                        Button {
                            syncEngine.startWiFiLibraryPrecache(isOnWiFi: wifiMonitor.isOnWiFi)
                        } label: {
                            Label("Pre-Cache Library on Wi-Fi", systemImage: "arrow.down.circle.fill")
                                .fontWeight(.semibold)
                        }
                        .tint(.green)
                        .disabled(!wifiMonitor.isOnWiFi || !authManager.isAuthenticated)

                        if !syncEngine.precacheProgressText.isEmpty {
                            Text(syncEngine.precacheProgressText)
                                .font(.caption)
                                .foregroundStyle(syncEngine.precacheNeedsReconnect ? Color.orange : Color.secondary)
                        }

                        if syncEngine.precacheNeedsReconnect {
                            Button("Reconnect Spotify for Library Access") {
                                authManager.startPKCELogin()
                            }
                            .font(.subheadline.weight(.semibold))
                            .tint(.green)
                        }
                    }

                    if !cachedDocs.isEmpty {
                        Button("Clear Online Cache (Keep Custom Lyrics)", role: .destructive) {
                            Task {
                                await syncEngine.lyricsStore.clearOnlineCache()
                                cachedDocs = await syncEngine.lyricsStore.allCachedDocuments()
                            }
                        }
                    }

                    ForEach(cachedDocs.prefix(25), id: \.trackKey) { doc in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(doc.trackTitle)
                                    .font(.subheadline.weight(.medium))
                                    .lineLimit(1)
                                Text(doc.source == .none ? "\(doc.artistName) • 30-day no-lyrics cache" : "\(doc.artistName) • \(doc.lines.count) lines")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Text(doc.source.shortBadge)
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(
                                    (doc.source == .none ? Color.gray : Color.green).opacity(0.18),
                                    in: Capsule()
                                )
                                .foregroundStyle(doc.source == .none ? Color.secondary : Color.green)
                        }
                    }
                } header: {
                    Text("4. Offline & Custom Lyrics Cache (\(cachedDocs.count) songs)")
                } footer: {
                    Text("Pre-Cache downloads lyrics for up to 150 Recent & Saved Spotify songs over Wi-Fi so driving uses zero lyrics data. Instrumental/no-lyrics tracks are remembered for 30 days to avoid repeat lookups.")
                }

                Section("5. Build & 7-Day Signing Stamp") {
                    let info = ProvisioningStamp.current
                    HStack {
                        Text("Last Updated")
                        Spacer()
                        Text(info.formattedBuiltDate)
                            .foregroundStyle(.secondary)
                            .font(.subheadline.monospacedDigit())
                    }
                    if let expiryText = info.formattedExpirationDate {
                        HStack {
                            Text("Profile Expires")
                            Spacer()
                            Text(expiryText)
                                .foregroundStyle(info.isExpiringSoon ? Color.orange : Color.green)
                                .font(.subheadline.monospacedDigit().weight(.semibold))
                        }
                    }
                }
            }
            .onChange(of: syncEngine.isPrecaching) { _, isRunning in
                if !isRunning {
                    Task {
                        cachedDocs = await syncEngine.lyricsStore.allCachedDocuments()
                    }
                }
            }
            .navigationTitle("Setup & Cache")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                cachedDocs = await syncEngine.lyricsStore.allCachedDocuments()
            }
        }
    }
}

private struct BackgroundLocationStatusRow: View {
    @ObservedObject var locationKeeper: BackgroundLocationKeeper

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Background Keep-Alive (Google Maps)", systemImage: "location.fill")
                    .font(.subheadline)
                Spacer()
                Image(systemName: locationKeeper.isAuthorizedForBackground ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(locationKeeper.isAuthorizedForBackground ? Color.green : Color.orange)
            }
            Text(locationKeeper.authorizationSummary)
                .font(.caption)
                .foregroundStyle(.secondary)
            if !locationKeeper.isAuthorizedForBackground {
                Button("Enable Background Keep-Alive") {
                    locationKeeper.requestPermissionIfNeeded()
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.borderedProminent)
                .tint(.green)
            }
        }
        .padding(.vertical, 4)
    }
}

/// Reads the app binary build timestamp and the embedded 7-day Personal Team provisioning expiration date.
struct ProvisioningStamp {
    let builtDate: Date
    let expirationDate: Date?

    var isExpiringSoon: Bool {
        guard let expirationDate else { return false }
        return expirationDate.timeIntervalSinceNow < 36 * 3600
    }

    var formattedBuiltDate: String {
        Self.formatter.string(from: builtDate)
    }

    var formattedExpirationDate: String? {
        guard let expirationDate else { return nil }
        let remainingHours = max(0, Int(expirationDate.timeIntervalSinceNow / 3600))
        let days = remainingHours / 24
        let hours = remainingHours % 24
        return "\(Self.formatter.string(from: expirationDate)) (\(days)d \(hours)h left)"
    }

    var compactFooterText: String {
        if let expirationDate {
            let remainingDays = max(0, Int((expirationDate.timeIntervalSinceNow / 86_400).rounded(.down)))
            return "Updated \(Self.shortFormatter.string(from: builtDate)) • \(remainingDays)d left on 7-day sign"
        }
        return "Updated \(Self.shortFormatter.string(from: builtDate))"
    }

    static let current: ProvisioningStamp = {
        let execDate: Date = {
            if let url = Bundle.main.executableURL,
               let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
               let mod = attrs[.modificationDate] as? Date {
                return mod
            }
            return Date()
        }()

        guard let provURL = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let rawData = try? Data(contentsOf: provURL),
              let startRange = rawData.range(of: Data("<plist".utf8)),
              let endRange = rawData.range(of: Data("</plist>".utf8), in: startRange.lowerBound..<rawData.endIndex) else {
            return ProvisioningStamp(builtDate: execDate, expirationDate: nil)
        }

        let plistData = rawData.subdata(in: startRange.lowerBound..<endRange.upperBound)
        if let dict = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any] {
            let exp = dict["ExpirationDate"] as? Date
            return ProvisioningStamp(builtDate: execDate, expirationDate: exp)
        }
        return ProvisioningStamp(builtDate: execDate, expirationDate: nil)
    }()

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    private static let shortFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d, h:mm a"
        return f
    }()
}
