import SwiftUI

/// Lets you paste `.lrc` or raw plain lyrics for ultra-rare songs that Spotify, LRCLIB, NetEase, and QQ all miss,
/// plus a live "Tap-to-Sync" recorder that stamps `[mm:ss.xx]` timestamps as Spotify plays!
struct CustomLyricsEditorView: View {
    @EnvironmentObject private var syncEngine: PlaybackSyncEngine
    @Environment(\.dismiss) private var dismiss

    enum EditorTab: String, CaseIterable {
        case paste = "Paste LRC / Text"
        case tapSync = "Tap-to-Sync"
    }

    @State private var selectedTab: EditorTab = .paste
    @State private var rawText: String = ""
    @State private var tapLines: [String] = []
    @State private var stampedLines: [LyricLine] = []
    @State private var currentTapCursor: Int = 0

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Picker("Mode", selection: $selectedTab) {
                    ForEach(EditorTab.allCases, id: \.self) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .onChange(of: selectedTab) { _, newTab in
                    if newTab == .tapSync {
                        prepareTapSyncLines()
                    }
                }

                if selectedTab == .paste {
                    pasteEditorPane
                } else {
                    tapToSyncPane
                }
            }
            .padding(.top, 8)
            .background(Color(red: 0.05, green: 0.06, blue: 0.09).ignoresSafeArea())
            .navigationTitle("Custom Lyrics")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") {
                        Task {
                            let finalLRC: String
                            if selectedTab == .tapSync && !stampedLines.isEmpty {
                                finalLRC = LRCParser.serializeToLRC(lines: stampedLines)
                            } else {
                                finalLRC = rawText
                            }
                            await syncEngine.saveCustomLyrics(rawText: finalLRC)
                            dismiss()
                        }
                    }
                    .fontWeight(.bold)
                    .disabled(rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && stampedLines.isEmpty)
                }
            }
            .onAppear {
                rawText = syncEngine.currentLyrics?.rawText ?? ""
            }
        }
    }

    private var pasteEditorPane: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Paste `.lrc` `[mm:ss.xx]` lyrics or plain un-synced text below. Saved offline permanently for **\(syncEngine.currentTrack?.cleanedTitle ?? "this track")**.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)

            TextEditor(text: $rawText)
                .font(.system(.body, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(10)
                .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
        }
    }

    private var tapToSyncPane: some View {
        VStack(spacing: 12) {
            HStack {
                Text("Spotify Time: \(formatMs(syncEngine.interpolatedProgressMs))")
                    .font(.subheadline.monospacedDigit().weight(.bold))
                    .foregroundStyle(.green)
                Spacer()
                Button("Reset Stamps") {
                    prepareTapSyncLines()
                }
                .font(.caption)
            }
            .padding(.horizontal, 16)

            if tapLines.isEmpty {
                ContentUnavailableView(
                    "Paste Lyrics First",
                    systemImage: "text.badge.plus",
                    description: Text("Switch to 'Paste LRC / Text', paste plain song lines, then come back here to tap timestamps.")
                )
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(tapLines.enumerated()), id: \.offset) { idx, text in
                            let isCurrent = idx == currentTapCursor
                            let stamped = idx < stampedLines.count ? stampedLines[idx] : nil

                            HStack {
                                Text(stamped.map { formatMs($0.timeMs) } ?? "--:--")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(stamped != nil ? Color.green : Color.secondary)
                                    .frame(width: 54, alignment: .leading)

                                Text(text)
                                    .font(.subheadline.weight(isCurrent ? .bold : .regular))
                                    .foregroundStyle(isCurrent ? Color.white : Color.white.opacity(0.65))
                                Spacer()
                            }
                            .padding(10)
                            .background(
                                isCurrent ? Color.green.opacity(0.22) : Color.white.opacity(0.04),
                                in: RoundedRectangle(cornerRadius: 10)
                            )
                        }
                    }
                    .padding(.horizontal, 16)
                }

                Button {
                    stampCurrentLine()
                } label: {
                    Text(currentTapCursor < tapLines.count
                         ? "Stamp Line \(currentTapCursor + 1) of \(tapLines.count) Now"
                         : "All Lines Stamped — Tap Save!")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .disabled(currentTapCursor >= tapLines.count)
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }
        }
    }

    private func prepareTapSyncLines() {
        let tagRegex = try? NSRegularExpression(pattern: #"\[[^\]]+\]"#)
        let cleaned = rawText
            .components(separatedBy: .newlines)
            .map { line -> String in
                guard let tagRegex else { return line }
                let range = NSRange(line.startIndex..<line.endIndex, in: line)
                return tagRegex.stringByReplacingMatches(in: line, range: range, withTemplate: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            .filter { !$0.isEmpty }

        tapLines = cleaned
        stampedLines = []
        currentTapCursor = 0
    }

    private func stampCurrentLine() {
        guard currentTapCursor < tapLines.count else { return }
        let lineText = tapLines[currentTapCursor]
        stampedLines.append(LyricLine(timeMs: syncEngine.interpolatedProgressMs, text: lineText))
        currentTapCursor += 1
        rawText = LRCParser.serializeToLRC(lines: stampedLines)
    }

    private func formatMs(_ ms: Int) -> String {
        let mins = ms / 60_000
        let secs = (ms % 60_000) / 1000
        let tenths = (ms % 1000) / 100
        return String(format: "%02d:%02d.%d", mins, secs, tenths)
    }
}
