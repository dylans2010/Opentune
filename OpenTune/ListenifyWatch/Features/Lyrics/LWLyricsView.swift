import Foundation
import SwiftUI

/// Lyrics that the iPhone has sent to this Apple Watch. Nothing is generated on
/// the watch; when the store is empty the screen says so.
@MainActor
final class LWLyricsCache: ObservableObject {
    static let shared = LWLyricsCache()

    @Published private(set) var current: LCWLyricsSnapshot?

    private var memory: [String: LCWLyricsSnapshot] = [:]
    private let directory: URL?

    private init() {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        let folder = base?.appendingPathComponent("OpenTune/WatchLyrics", isDirectory: true)
        if let folder {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        directory = folder
    }

    func load(trackID: String?) {
        guard let trackID, !trackID.isEmpty else {
            current = nil
            return
        }
        current = lyrics(for: trackID)
    }

    func lyrics(for trackID: String) -> LCWLyricsSnapshot? {
        if let cached = memory[trackID] { return cached }
        guard let url = fileURL(for: trackID),
              let data = try? Data(contentsOf: url),
              let snapshot = try? LCWCodec.decode(LCWLyricsSnapshot.self, from: data) else {
            return nil
        }
        memory[trackID] = snapshot
        return snapshot
    }

    /// Called when a lyrics message arrives from the iPhone.
    func store(_ snapshot: LCWLyricsSnapshot) {
        memory[snapshot.trackID] = snapshot
        if let url = fileURL(for: snapshot.trackID), let data = try? LCWCodec.encode(snapshot) {
            try? data.write(to: url, options: [.atomic])
        }
        if current?.trackID == nil || current?.trackID == snapshot.trackID {
            current = snapshot
        }
    }

    func remove(trackID: String) {
        memory.removeValue(forKey: trackID)
        if let url = fileURL(for: trackID) {
            try? FileManager.default.removeItem(at: url)
        }
        if current?.trackID == trackID { current = nil }
    }

    func totalBytes() -> Int64 {
        guard let directory else { return 0 }
        let contents = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return contents.reduce(Int64(0)) { total, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return total + Int64(size)
        }
    }

    private func fileURL(for trackID: String) -> URL? {
        guard let directory else { return nil }
        let safe = trackID.replacingOccurrences(of: "/", with: "_")
        return directory.appendingPathComponent(safe + ".json")
    }
}

struct LWLyricsView: View {
    @EnvironmentObject private var app: LWAppCoordinator
    @StateObject private var cache = LWLyricsCache.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let track = app.playback.snapshot?.track, let snapshot = cache.current, snapshot.trackID == track.id, !snapshot.lines.isEmpty {
                lyricsList(snapshot)
            } else {
                VStack(spacing: 10) {
                    LWEmptyState(
                        symbol: "quote.bubble",
                        title: "Lyrics Not Here Yet",
                        message: "Lyrics appear on your Apple Watch after your iPhone sends them for this song."
                    )
                    LWPrimaryButton(title: "Refresh", systemImage: "arrow.clockwise") {
                        app.refreshConnection()
                    }
                }
                .padding(.horizontal, 6)
            }
        }
        .navigationTitle("Lyrics")
        .task(id: app.playback.snapshot?.track?.id) {
            cache.load(trackID: app.playback.snapshot?.track?.id)
        }
    }

    private func lyricsList(_ snapshot: LCWLyricsSnapshot) -> some View {
        let activeIndex = snapshot.lineIndex(at: app.playback.position)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(Array(snapshot.lines.enumerated()), id: \.element.id) { index, line in
                        Button {
                            LWHaptics.tap()
                            app.playback.seek(to: line.start)
                        } label: {
                            VStack(spacing: 1) {
                                Text(line.text)
                                    .font(.system(.body, design: .rounded).weight(index == activeIndex ? .semibold : .regular))
                                    .foregroundStyle(index == activeIndex ? LWPalette.accent : LWPalette.primaryText.opacity(index == activeIndex ? 1 : 0.55))
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                if let translation = line.translatedText, !translation.isEmpty {
                                    Text(translation)
                                        .font(.system(.caption2, design: .rounded))
                                        .foregroundStyle(LWPalette.secondaryText)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(index)
                        .accessibilityLabel(line.text)
                        .accessibilityHint("Skips to this line")
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 8)
            }
            .onChange(of: activeIndex) { newIndex in
                guard let newIndex else { return }
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) {
                    proxy.scrollTo(newIndex, anchor: .center)
                }
            }
            .onAppear {
                if let activeIndex {
                    proxy.scrollTo(activeIndex, anchor: .center)
                }
            }
        }
        .overlay(alignment: .bottom) {
            if !snapshot.isSynchronized {
                Text("Timed lyrics are not available for this song.")
                    .font(.system(size: 9, design: .rounded))
                    .foregroundStyle(LWPalette.secondaryText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(LWPalette.card, in: Capsule())
                    .padding(.bottom, 4)
                    .accessibilityLabel("Timed lyrics are not available for this song")
            }
        }
    }
}
