import OpenTuneCore
import SwiftUI

struct PlaylistExpansionSection: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var suggestions: PlaylistSuggestionStore
    @StateObject private var previews = PreviewCoordinator()

    let playlistId: String

    @State private var addedIds: Set<String> = []
    @State private var dismissedIds: Set<String> = []

    private var playlist: LocalPlaylist? { library.playlist(playlistId) }

    var body: some View {
        if let playlist, !playlist.songs.isEmpty {
            let visible = Array(
                suggestions.candidates(for: playlist, excluding: dismissedIds.union(addedIds))
                    .prefix(PlaylistSuggestionStore.pageSize)
            )
            let loading = suggestions.isLoading(playlistId)
            VStack(alignment: .leading, spacing: AppSpacing.sm) {
                header(playlist, visible: visible, loading: loading)

                if visible.isEmpty {
                    if loading {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, AppSpacing.sm)
                    } else {
                        Text("No recommendations for this playlist right now.")
                            .font(.subheadline)
                            .foregroundStyle(AppTheme.subtle)
                    }
                } else {
                    VStack(spacing: AppSpacing.sm) {
                        ForEach(visible) { song in
                            row(song, in: playlist)
                                .transition(.asymmetric(
                                    insertion: .move(edge: .bottom).combined(with: .opacity),
                                    removal: .move(edge: .top).combined(with: .scale(scale: 0.96, anchor: .top)).combined(with: .opacity)
                                ))
                        }
                    }
                    .animation(.spring(duration: 0.45, bounce: 0.18), value: visible.map(\.videoId))
                }
            }
            .padding(AppSpacing.md)
            .intelligenceCard()
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: AppSpacing.md, leading: AppSpacing.md, bottom: AppSpacing.md, trailing: AppSpacing.md))
            .task(id: playlistId) {
                if suggestions.candidates(for: playlist, excluding: dismissedIds).count < PlaylistSuggestionStore.pageSize {
                    await suggestions.generate(for: playlistId, merge: .append)
                }
            }
        }
    }

    private func header(_ playlist: LocalPlaylist, visible: [Song], loading: Bool) -> some View {
        HStack(spacing: AppSpacing.sm) {
            MusicSparklesSymbol(size: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text("Add to \(playlist.name)")
                    .font(.headline)
                    .foregroundStyle(AppTheme.primaryText)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Text("Picked from what's already in this playlist")
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Button {
                refresh(visible)
            } label: {
                Group {
                    if loading {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.subheadline.weight(.semibold))
                    }
                }
                .foregroundStyle(AppTheme.primaryText)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .background(Color.primary.opacity(0.07), in: Circle())
            .disabled(loading || visible.isEmpty)
            .accessibilityLabel("Refresh recommendations")
        }
    }

    private func row(_ song: Song, in playlist: LocalPlaylist) -> some View {
        let added = addedIds.contains(song.videoId)
        return HStack(spacing: AppSpacing.sm) {
            Artwork(url: song.thumbnailUrl)
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(AppTheme.primaryText)
                    .lineLimit(1)
                SubtitleLine(text: song.artist, explicit: song.isExplicit == true)
            }
            Spacer(minLength: 0)
            PreviewButton(song: song, previews: previews)
            Button {
                add(song)
            } label: {
                Image(systemName: added ? "checkmark.circle.fill" : "plus.circle.fill")
                    .font(.title2)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(added ? AppTheme.subtle : AppTheme.textAccent)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(added)
            .accessibilityLabel(added ? "Added \(song.title)" : "Add \(song.title) to \(playlist.name)")
        }
    }

    private func add(_ song: Song) {
        guard library.add(song, to: playlistId) else { return }
        addedIds.insert(song.videoId)
        Task {
            await UserMusicRecommendationManager.shared.recordPreference(for: song, event: .addedToPlaylist)
            await UserMusicRecommendationManager.shared.recordOutcome(for: song, outcome: .selected)
        }
        Haptics.notification(.success)
    }

    private func refresh(_ visible: [Song]) {
        Haptics.selection()
        dismissedIds.formUnion(visible.map(\.videoId))
        addedIds.subtract(visible.map(\.videoId))
        Task {
            for song in visible {
                await UserMusicRecommendationManager.shared.recordOutcome(for: song, outcome: .rejected)
            }
        }
        guard let playlist else { return }
        let remaining = suggestions.candidates(for: playlist, excluding: dismissedIds).count
        if remaining < PlaylistSuggestionStore.pageSize {
            Task { await suggestions.generate(for: playlistId, merge: .append, rotate: true) }
        }
    }
}
