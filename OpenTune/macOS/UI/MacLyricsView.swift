import OpenTuneCore
import SwiftUI

struct MacLyricsView: View {
    @EnvironmentObject private var player: MacPlayer

    @State private var isAutoScrollEnabled = true
    @State private var hoveredIndex: Int?

    private var lyricsLines: [LyricLine] {
        if case let .synced(lines, _) = player.lyrics {
            return lines
        }
        return []
    }

    private var plainLyrics: String? {
        if case let .plain(text, _) = player.lyrics {
            return text
        }
        return nil
    }

    private var lyricsSource: String? {
        player.lyrics?.source
    }

    private var activeIndex: Int {
        guard !lyricsLines.isEmpty else { return -1 }
        let positionMs = Int64(max(0, player.position) * 1000.0)
        return lyricsLines.activeIndex(positionMs)
    }

    private var hasSyncedTimestamps: Bool {
        lyricsLines.contains { $0.startMs > 0 }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
                .opacity(0.4)
            content
        }
    }

    private var header: some View {
        HStack(spacing: MacSpacing.xs) {
            Text("Lyrics")
                .font(MacType.cardTitle)
                .foregroundStyle(MacTheme.primaryText)

            if let source = lyricsSource, !source.isEmpty {
                Text(source)
                    .font(.caption2)
                    .foregroundStyle(MacTheme.subtle)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(MacTheme.elevatedSurface.opacity(0.6), in: Capsule())
            }

            Spacer()

            if hasSyncedTimestamps && !lyricsLines.isEmpty {
                Toggle(isOn: $isAutoScrollEnabled) {
                    Label("Auto-Scroll", systemImage: "arrow.up.and.down.text.horizontal")
                        .font(.caption)
                }
                .toggleStyle(.button)
                .controlSize(.small)
                .help("Keep active lyric line centered")
            }
        }
        .padding(.horizontal, MacSpacing.md)
        .padding(.vertical, MacSpacing.sm)
    }

    @ViewBuilder
    private var content: some View {
        if player.current == nil {
            ContentUnavailableView(
                "Nothing Playing",
                systemImage: "music.note",
                description: Text("Play a song to view lyrics.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if !lyricsLines.isEmpty {
            syncedOrLineView
        } else if let plain = plainLyrics, !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            plainLyricsView(plain)
        } else {
            ContentUnavailableView(
                "No Lyrics Available",
                systemImage: "quote.bubble",
                description: Text("Lyrics couldn't be found for this track.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var syncedOrLineView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: MacSpacing.sm) {
                    ForEach(Array(lyricsLines.enumerated()), id: \.offset) { index, line in
                        lyricRow(index: index, line: line)
                            .id(index)
                    }
                }
                .padding(.horizontal, MacSpacing.md)
                .padding(.vertical, MacSpacing.lg)
            }
            .onChange(of: activeIndex) { _, newIndex in
                guard isAutoScrollEnabled, newIndex >= 0 else { return }
                withAnimation(.easeInOut(duration: 0.35)) {
                    proxy.scrollTo(newIndex, anchor: .center)
                }
            }
            .onAppear {
                if isAutoScrollEnabled, activeIndex >= 0 {
                    proxy.scrollTo(activeIndex, anchor: .center)
                }
            }
        }
    }

    @ViewBuilder
    private func lyricRow(index: Int, line: LyricLine) -> some View {
        let isCurrent = hasSyncedTimestamps && index == activeIndex
        let isPast = hasSyncedTimestamps && activeIndex >= 0 && index < activeIndex
        let isUpcoming = hasSyncedTimestamps && activeIndex >= 0 && index > activeIndex
        let isHovered = hoveredIndex == index
        let displayText = line.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "•••" : line.text

        // No button: a click on a lyric must never seek playback. The row is
        // informational, exactly like the iOS surface.
        HStack(alignment: .firstTextBaseline, spacing: MacSpacing.xs) {
            if hasSyncedTimestamps {
                Text(formatTimestamp(ms: line.startMs))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(isCurrent ? MacTheme.accent : MacTheme.tertiaryText)
                    .frame(width: 38, alignment: .leading)
                    .opacity(isHovered || isCurrent ? 1 : 0.45)
            }

            Text(displayText)
                .font(isCurrent ? .title3.weight(.bold) : (isPast ? .title3.weight(.regular) : .title3.weight(.medium)))
                .foregroundStyle(
                    isCurrent
                        ? MacTheme.primaryText
                        : (isPast ? MacTheme.subtle.opacity(0.65) : MacTheme.subtle.opacity(0.75))
                )
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, MacSpacing.sm)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: MacRadius.sm, style: .continuous)
                .fill(
                    isCurrent
                        ? MacTheme.accent.opacity(0.14)
                        : (isHovered && !isUpcoming ? MacTheme.elevatedSurface.opacity(0.55) : Color.clear)
                )
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            hoveredIndex = hovering ? index : nil
        }
        .animation(.easeOut(duration: 0.18), value: isCurrent)
        .opacity(isUpcoming ? 0.9 : 1)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    private func plainLyricsView(_ text: String) -> some View {
        ScrollView {
            Text(text)
                .font(.body)
                .lineSpacing(6)
                .foregroundStyle(MacTheme.primaryText)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(MacSpacing.md)
        }
    }

    private func formatTimestamp(ms: Int64) -> String {
        let totalSeconds = max(0, Int(ms / 1000))
        return String(format: "%d:%02d", totalSeconds / 60, totalSeconds % 60)
    }
}
