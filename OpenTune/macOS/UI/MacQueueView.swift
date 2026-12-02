import OpenTuneCore
import SwiftUI

struct MacQueueView: View {
    @EnvironmentObject private var player: MacPlayer
    @EnvironmentObject private var library: MacLibrary

    @State private var hoveredIndex: Int?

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
            Text("Up Next")
                .font(MacType.cardTitle)
                .foregroundStyle(MacTheme.primaryText)

            Text("\(player.queue.count)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(MacTheme.subtle)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(MacTheme.elevatedSurface.opacity(0.6), in: Capsule())

            Spacer()

            if player.queue.count > 1 || (!player.queue.isEmpty && player.current == nil) {
                Button("Clear") {
                    clearUpcomingQueue()
                }
                .buttonStyle(.plain)
                .font(.caption.weight(.medium))
                .foregroundStyle(MacTheme.textAccent)
                .help("Clear upcoming tracks")
            }
        }
        .padding(.horizontal, MacSpacing.md)
        .padding(.vertical, MacSpacing.sm)
    }

    @ViewBuilder
    private var content: some View {
        if player.queue.isEmpty {
            ContentUnavailableView(
                "Queue is Empty",
                systemImage: "music.note.list",
                description: Text("Songs you play or add will appear here.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                ForEach(Array(player.queue.enumerated()), id: \.offset) { index, song in
                    queueRow(index: index, song: song)
                        .listRowInsets(EdgeInsets(top: 2, leading: MacSpacing.xs, bottom: 2, trailing: MacSpacing.xs))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
                .onMove { source, destination in
                    player.moveQueueItem(from: source, to: destination)
                }
                .onDelete { offsets in
                    for idx in offsets.sorted(by: >) {
                        player.removeQueueItem(at: idx)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }

    private func queueRow(index: Int, song: Song) -> some View {
        let isCurrent = index == player.queueIndex
        let isHovered = hoveredIndex == index

        return HStack(spacing: MacSpacing.xs) {
            ZStack {
                if isCurrent {
                    MacLiveEqualizerView(isAnimating: player.isPlaying, color: MacTheme.accent, barWidth: 2.5, maxHeight: 12)
                } else if isHovered {
                    Button {
                        player.play(song, in: player.queue)
                    } label: {
                        Image(systemName: "play.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(MacTheme.accent)
                    }
                    .buttonStyle(.plain)
                } else {
                    Text("\(index + 1)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(MacTheme.subtle)
                }
            }
            .frame(width: 24, alignment: .center)

            MacArtworkImage(url: song.thumbnailUrl, size: 36, cornerRadius: MacRadius.xs)

            VStack(alignment: .leading, spacing: 1) {
                Text(song.title)
                    .font(.subheadline.weight(isCurrent ? .semibold : .medium))
                    .foregroundStyle(isCurrent ? MacTheme.textAccent : MacTheme.primaryText)
                    .lineLimit(1)

                Text(song.artist)
                    .font(.caption)
                    .foregroundStyle(MacTheme.subtle)
                    .lineLimit(1)
            }

            Spacer(minLength: MacSpacing.xs)

            if isHovered && !isCurrent {
                Button {
                    player.removeQueueItem(at: index)
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(MacTheme.subtle)
                        .padding(4)
                }
                .buttonStyle(.plain)
                .help("Remove from Queue")
            } else if let durationText = song.durationText, !durationText.isEmpty {
                Text(durationText)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(MacTheme.subtle)
            }
        }
        .padding(.horizontal, MacSpacing.xs)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: MacRadius.sm, style: .continuous)
                .fill(
                    isCurrent
                        ? MacTheme.accent.opacity(0.12)
                        : (isHovered ? MacTheme.elevatedSurface.opacity(0.65) : Color.clear)
                )
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            hoveredIndex = hovering ? index : nil
        }
        .onTapGesture(count: 2) {
            player.play(song, in: player.queue)
        }
        .contextMenu {
            Button {
                player.play(song, in: player.queue)
            } label: {
                Label("Play Now", systemImage: "play.fill")
            }

            Button {
                library.toggleLike(song)
            } label: {
                let liked = library.isLiked(song)
                Label(liked ? "Unlike" : "Like", systemImage: liked ? "heart.slash" : "heart")
            }

            if !isCurrent {
                Divider()
                Button(role: .destructive) {
                    player.removeQueueItem(at: index)
                } label: {
                    Label("Remove from Queue", systemImage: "trash")
                }
            }
        }
    }

    private func clearUpcomingQueue() {
        let lowerBound = player.current == nil ? 0 : player.queueIndex + 1
        guard player.queue.count > lowerBound else { return }
        for idx in stride(from: player.queue.count - 1, through: lowerBound, by: -1) {
            player.removeQueueItem(at: idx)
        }
    }
}
