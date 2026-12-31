import OpenTuneCore
import SwiftUI

struct CollectionShelfView: View {
    let browseId: String
    var initialTitle: String?

    @Environment(\.openRoute) private var openRoute

    @State private var items: [ShelfItem] = []
    @State private var loading = false
    @State private var structuredError: StructuredNetworkError?

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: 150), spacing: AppSpacing.md)]
    }

    var body: some View {
        ScrollView {
            if items.isEmpty {
                if loading {
                    LoadingState(message: "Loading…")
                        .padding(.top, 80)
                } else if let structuredError {
                    if structuredError == .offline {
                        OfflineState { Task { await load() } }
                            .padding(.top, 80)
                    } else {
                        ErrorState(message: structuredError.userMessage) { Task { await load() } }
                            .padding(.top, 80)
                    }
                } else {
                    EmptyState(
                        systemImage: "square.stack",
                        title: "Nothing Here Yet",
                        message: "This page doesn't list any albums or playlists."
                    )
                    .padding(.top, 80)
                }
            } else {
                LazyVGrid(columns: columns, alignment: .leading, spacing: AppSpacing.lg) {
                    ForEach(items) { item in
                        Button {
                            Haptics.selection()
                            if let id = item.browseId {
                                openRoute?(.of(browseId: id, title: item.title))
                            }
                        } label: {
                            if item.type == .album {
                                albumShelfCard(item)
                            } else {
                                MediaCard(
                                    title: item.title,
                                    subtitle: item.subtitle,
                                    thumbnailUrl: item.thumbnailUrl,
                                    explicit: item.explicit,
                                    isCircle: BrowseType.of(item.browseId ?? "") == .artist,
                                    width: nil
                                )
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(AppSpacing.md)
            }
        }
        .navigationTitle(initialTitle ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .bottomScrollClearance()
        .background {
            // Player-style animated backdrop: the first album's motion
            // rendition washes the grid, same treatment as SongAlbumView.
            if let backdropAlbum = items.first(where: { $0.type == .album }),
               let request = backdropMotionRequest(for: backdropAlbum) {
                ZStack {
                    MotionArtworkFullscreenSurface(request: request) { _ in }
                        .id(backdropAlbum.id)
                    LinearGradient(
                        colors: [AppTheme.background.opacity(0.55), AppTheme.background.opacity(0.82), AppTheme.background],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .allowsHitTesting(false)
                }
                .ignoresSafeArea()
            }
        }
        .task {
            if items.isEmpty { await load() }
        }
    }

    /// Motion-artwork keys for an album shelf item — browseId album key plus
    /// the artist|title name key parsed from the shelf subtitle.
    private func albumMotionKeys(for item: ShelfItem) -> [String] {
        let artist = InnertubeParser.artistFromSubtitle(item.subtitle)
        let synthetic = Song(videoId: item.videoId ?? "", title: item.title, artist: artist, albumId: item.browseId, albumName: item.title)
        return MotionArtworkPolicy.albumKeys(browseId: item.browseId, title: item.title, songs: [synthetic])
    }

    private func backdropMotionRequest(for item: ShelfItem) -> MotionArtworkRequest? {
        let keys = albumMotionKeys(for: item)
        guard !keys.isEmpty else { return nil }
        return MotionArtworkRequest(
            albumKeys: keys,
            title: item.title,
            artist: InnertubeParser.artistFromSubtitle(item.subtitle),
            prefersTall: true
        )
    }

    /// Album card — always the release's own cover, never an artist image;
    /// the motion-artwork rendition plays when the release has one.
    private func albumShelfCard(_ item: ShelfItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            MotionArtworkView(
                albumKeys: albumMotionKeys(for: item),
                albumTitle: item.title,
                artist: InnertubeParser.artistFromSubtitle(item.subtitle),
                staticURL: item.thumbnailUrl,
                size: Art.card,
                corner: 10
            )
            .aspectRatio(1, contentMode: .fit)

            Text(item.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppTheme.primaryText)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)

            if !item.subtitle.isEmpty || item.explicit {
                SubtitleLine(text: item.subtitle, explicit: item.explicit, font: .caption)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel([item.title, item.explicit ? "Explicit" : nil, item.subtitle.isEmpty ? nil : item.subtitle].compactMap { $0 }.joined(separator: ", "))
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
            items = try await MusicRepository.browseItems(browseId)
            structuredError = nil
        } catch {
            structuredError = StructuredNetworkError.from(error)
        }
    }
}
