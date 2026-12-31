import OpenTuneCore
import SwiftUI

struct ArtistSongsView: View {
    @PlayerHandle private var player
    @Environment(\.openRoute) private var openRoute

    let name: String
    let browseId: String
    /// The artist channel browseId — lets the list resolve Spotify stream
    /// counts through ArtistMetadata. Nil when the caller only knows the
    /// songs playlist.
    var artistBrowseId: String? = nil

    @State private var songs: [Song] = []
    @State private var metadata: ArtistMetadata?
    @State private var loading = false
    @State private var structuredError: StructuredNetworkError?

    var body: some View {
        Group {
            if songs.isEmpty {
                if loading {
                    LoadingState(message: "Loading Songs…")
                } else if let structuredError {
                    if structuredError == .offline {
                        OfflineState { Task { await load() } }
                    } else {
                        ErrorState(message: structuredError.userMessage) { Task { await load() } }
                    }
                } else {
                    EmptyState(
                        systemImage: "music.note.list",
                        title: "No Songs",
                        message: "This artist doesn't have any playable songs here."
                    )
                }
            } else {
                VStack(spacing: 0) {
                    HStack(spacing: AppSpacing.sm) {
                        Button {
                            Haptics.impact(.light)
                            player.play(songs, source: .route(title: name, icon: "music.mic", route: .artist(browseId: browseId)))
                        } label: {
                            Label("Play", systemImage: "play.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .liquidGlassButton(prominent: true)

                        Button {
                            Haptics.impact(.light)
                            ShuffleModePresenter.shared.activate(for: player, songs: songs, source: .route(title: name, icon: "music.mic", route: .artist(browseId: browseId)))
                        } label: {
                            Label("Shuffle", systemImage: "shuffle")
                                .frame(maxWidth: .infinity)
                        }
                        .liquidGlassButton(prominent: false)
                    }
                    .textCase(nil)
                    .padding(.horizontal, AppSpacing.md)
                    .padding(.vertical, AppSpacing.xs)

                    List {
                        ForEach(songs.indexed) { entry in
                            let index = entry.index
                            let song = entry.song
                            SongRow(
                                song: song,
                                number: index + 1,
                                subtitle: song.albumName?.isEmpty == false ? song.albumName : song.artist,
                                trailingText: playcountText(for: song),
                                showsArtworkWithNumber: true
                            ) {
                                player.play(songs, from: index, source: .route(title: name, icon: "music.mic", route: .artist(browseId: artistBrowseId ?? browseId)))
                            }
                            .listRowBackground(Color.clear)
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
        }
        .navigationTitle(name.isEmpty ? "Songs" : name)
        .navigationBarTitleDisplayMode(.inline)
        .bottomScrollClearance()
        .task {
            if songs.isEmpty { await load() }
        }
        .task(id: artistBrowseId) {
            await loadPlaycounts()
        }
    }

    /// Spotify stream count for the row — matched by normalized title; never
    /// fabricated, so unknown songs show nothing.
    private func playcountText(for song: Song) -> String? {
        guard FeatureFlags.isEnabled(FeatureFlags.spotifyArtistStats),
              let metadata, let count = metadata.playcount(for: song) else { return nil }
        return ArtistMetadata.formattedPlaycount(count)
    }

    private func loadPlaycounts() async {
        guard FeatureFlags.isEnabled(FeatureFlags.spotifyArtistStats),
              let artistBrowseId else { return }
        if metadata == nil {
            metadata = await ArtistMetadataManager.shared.cached(for: artistBrowseId)
        }
        if let resolved = await ArtistMetadataManager.shared.metadata(for: artistBrowseId, name: name.isEmpty ? nil : name, thumbnailUrl: nil) {
            metadata = resolved
        }
    }

    private func load() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        guard await NetworkMonitor.shared.isOnline else {
            structuredError = .offline
            return
        }
        do {
            let page = try await MusicRepository.playlistAllTracks(browseId)
            songs = page.songs
            structuredError = nil
        } catch {
            structuredError = StructuredNetworkError.from(error)
        }
    }
}
