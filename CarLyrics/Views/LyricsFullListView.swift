import SwiftUI

struct LyricsFullListView: View {
    @EnvironmentObject private var syncEngine: PlaybackSyncEngine
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let doc = syncEngine.currentLyrics, !doc.lines.isEmpty {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 14) {
                                ForEach(Array(doc.lines.enumerated()), id: \.offset) { idx, line in
                                    let isActive = idx == syncEngine.activeLineIndex
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(line.text)
                                            .font(.system(size: isActive ? 21 : 16, weight: isActive ? .bold : .medium, design: .rounded))
                                            .foregroundStyle(isActive ? Color.white : Color.white.opacity(0.45))

                                        if let trans = line.translation, !trans.isEmpty {
                                            Text(trans)
                                                .font(.caption)
                                                .foregroundStyle(isActive ? Color.green : Color.white.opacity(0.32))
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.vertical, 6)
                                    .padding(.horizontal, 12)
                                    .background(
                                        isActive ? Color.green.opacity(0.16) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 12)
                                    )
                                    .id(idx)
                                }
                            }
                            .padding(16)
                        }
                        .onChange(of: syncEngine.activeLineIndex) { _, newIdx in
                            guard newIdx >= 0 else { return }
                            withAnimation(.easeInOut(duration: 0.25)) {
                                proxy.scrollTo(newIdx, anchor: .center)
                            }
                        }
                        .onAppear {
                            if syncEngine.activeLineIndex >= 0 {
                                proxy.scrollTo(syncEngine.activeLineIndex, anchor: .center)
                            }
                        }
                    }
                } else {
                    ContentUnavailableView(
                        "No Lyrics Loaded",
                        systemImage: "music.note.list",
                        description: Text("Switch provider or paste custom lyrics for this song.")
                    )
                }
            }
            .background(Color(red: 0.05, green: 0.06, blue: 0.09).ignoresSafeArea())
            .navigationTitle(syncEngine.currentTrack?.cleanedTitle ?? "Lyrics")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
