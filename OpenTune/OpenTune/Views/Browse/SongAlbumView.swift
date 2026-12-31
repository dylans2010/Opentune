import OpenTuneCore
import SwiftUI

/// Album and playlist page. The header always shows the real album or song
/// cover — never an artist picture. When the catalogue provider has no usable
/// cover, the iTunes Search API resolves the release or track artwork.
struct SongAlbumView: View {
    @PlayerHandle private var player
    @EnvironmentObject private var library: Library
    @ObservedObject private var musicBrainzRuntime = MusicBrainzRuntime.shared
    @Environment(\.openMusicBrainz) private var openMusicBrainz
    @AppStorage("appearance.artworkColors") private var artworkColors = true

    let browseId: String
    var initialTitle: String?

    @State private var page: CollectionPage?
    @State private var searchText = ""
    @State private var cachedDurationText = ""
    @State private var loading = false
    @State private var structuredError: StructuredNetworkError?
    @State private var headerTint: Color?
    @State private var downloadedAllBanner = false
    @State private var motionTarget: MotionArtworkTarget?
    @State private var itunesCoverURL: String?

    private var collectionSource: PlaybackSource {
        let title = page.map { $0.title.isEmpty ? (initialTitle ?? "") : $0.title } ?? initialTitle ?? ""
        return .route(title: title, icon: "square.stack", route: .collection(browseId: browseId, title: title))
    }

    private var shareURL: URL {
        URL(string: "https://music.youtube.com/browse/\(browseId)")!
    }

    private var displayedSongs: [Song] {
        guard let page else { return [] }
        guard !searchText.isEmpty else { return page.songs }
        return page.songs.filter {
            FuzzyMatcher.matches(query: searchText, in: [$0.title, $0.artist, $0.albumName ?? ""])
        }
    }

    /// Cover taken from the release's own tracks — a song thumbnail is album
    /// artwork, never an artist photo.
    private var trackCoverURL: String? {
        guard let page else { return nil }
        if BrowseType.of(browseId) == .album {
            let title = page.title.isEmpty ? (initialTitle ?? "") : page.title
            if let match = page.songs.first(where: {
                guard let album = $0.albumName, !album.isEmpty, !title.isEmpty else { return false }
                return FuzzyMatcher.normalize(album) == FuzzyMatcher.normalize(title)
            }), let url = match.thumbnailUrl, !url.isEmpty {
                return url
            }
        }
        return page.songs.first(where: { !($0.thumbnailUrl ?? "").isEmpty })?.thumbnailUrl
    }

    /// The provider's own cover for an album page. Playlist pages never use
    /// their own thumbnail here because it can be an artist or collage image.
    private var providerCoverURL: String? {
        guard let page else { return nil }
        if BrowseType.of(browseId) == .album, let url = page.thumbnailUrl, !url.isEmpty {
            return url
        }
        return trackCoverURL
    }

    /// Final header artwork: iTunes release/track cover first when resolved,
    /// then the provider cover taken from the release or its tracks.
    private var headerArtworkURL: String? {
        itunesCoverURL ?? providerCoverURL ?? trackCoverURL
    }

    private var albumTitle: String {
        page?.title.isEmpty == false ? (page?.title ?? "") : (initialTitle ?? "")
    }

    private var albumArtist: String {
        page?.songs.first?.artist ?? ""
    }

    private var searchPrompt: String {
        let name = albumTitle
        return name.isEmpty ? "Search Playlist" : "Search \(name)"
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                collectionContent
                AdKitPlacementSlot(placement: .albumBrowsing, adType: .banner)
            }
        }
        .playlistBackdrop(headerArtworkURL)
        .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .automatic), prompt: Text(searchPrompt))
        .bottomScrollClearance()
        .navigationTitle(albumTitle)
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            collectionToolbar
        }
        .task {
            if page == nil {
                await load()
            }
        }
        .task(id: "\(browseId)|\(albumTitle)|\(albumArtist)|\(page?.songs.first?.videoId ?? "")|\(page?.songs.first?.title ?? "")") {
            await resolveITunesCover()
        }
        .onChange(of: library.downloads.count) {
            if downloadedAllBanner, let page, page.songs.allSatisfy({ library.isDownloaded($0) }) {
                downloadedAllBanner = false
            }
        }
        .task(id: downloadedAllBanner) {
            guard downloadedAllBanner else { return }
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            downloadedAllBanner = false
        }
        .task(id: headerArtworkURL) {
            await extractHeaderTint(from: headerArtworkURL)
        }
        .background {
            // Player-style animated background: when the release has motion
            // artwork, its tall rendition washes the whole page under the
            // static-artwork tint.
            if let motionTarget, !motionTarget.keys.isEmpty {
                ZStack {
                    MotionArtworkFullscreenSurface(
                        request: MotionArtworkRequest(
                            albumKeys: motionTarget.keys,
                            title: motionTarget.title,
                            artist: page?.songs.first?.artist,
                            prefersTall: true
                        )
                    ) { _ in }
                    .id(motionTarget.keys.joined(separator: "|"))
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
    }

    @ViewBuilder
    private var collectionContent: some View {
        if let page {
            collectionHeader(for: page)

            if downloadedAllBanner {
                Label("Download Queued", systemImage: "arrow.down.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.textAccent)
                    .padding(.bottom, AppSpacing.sm)
            }

            collectionTracksSection

            if let d = page.description, !d.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    SectionTitle(title: "About")
                    Text(d)
                        .font(.footnote)
                        .foregroundStyle(AppTheme.subtle)
                }
                .padding()
            }
        } else if let structuredError {
            if structuredError == .offline {
                OfflineState { Task { await load() } }
            } else {
                ErrorState(message: structuredError.userMessage) { Task { await load() } }
            }
        } else {
            LoadingState(message: "Loading…")
        }
    }

    private func collectionHeader(for page: CollectionPage) -> some View {
        DetailHeader(
            cover: {
                if let motionTarget {
                    MotionArtworkView(
                        albumKeys: motionTarget.keys,
                        albumTitle: albumTitle,
                        artist: albumArtist,
                        staticURL: headerArtworkURL,
                        size: Art.header,
                        corner: 14
                    )
                } else {
                    Artwork(url: headerArtworkURL, size: Art.header, corner: 14)
                }
            },
            subtitle: page.subtitle,
            countText: songCount(page.songs.count),
            durationText: cachedDurationText,
            isExplicit: BrowseType.of(browseId) == .album && page.songs.contains { $0.isExplicit == true },
            showsDownload: true,
            allDownloaded: !page.songs.isEmpty && page.songs.allSatisfy { library.isDownloaded($0) },
            isEmpty: page.songs.isEmpty,
            playTint: artworkColors ? AppTheme.adaptiveTint(from: headerTint) : AppTheme.accent,
            onPlay: { player.play(page.songs, source: collectionSource) },
            onShuffle: { ShuffleModePresenter.shared.activate(for: player, songs: page.songs, source: collectionSource) },
            onDownload: {
                library.downloadAll(page.songs, batchTitle: albumTitle)
                downloadedAllBanner = true
            }
        )
    }

    @ViewBuilder
    private var collectionTracksSection: some View {
        if displayedSongs.isEmpty {
            EmptyState(
                systemImage: searchText.isEmpty ? "music.note.list" : "magnifyingglass",
                title: searchText.isEmpty ? "No Tracks Available" : "No Matching Songs",
                message: searchText.isEmpty ? "This collection doesn't have any playable tracks." : "Try a different title or artist."
            )
        } else {
            let isAlbum = BrowseType.of(browseId) == .album
            let sections = Self.discSections(displayedSongs)
            VStack(alignment: .leading, spacing: AppSpacing.md) {
                ForEach(sections, id: \.disc) { section in
                    if sections.count > 1 {
                        Text("Disc \(section.disc)")
                            .font(.headline)
                            .foregroundStyle(AppTheme.primaryText)
                            .padding(.horizontal)
                    }
                    LazyVStack(spacing: 10) {
                        ForEach(section.songs.indexed) { entry in
                            let i = entry.index
                            let song = entry.song
                            SongRow(song: song, number: isAlbum ? (song.trackNumber ?? i + 1) : nil) {
                                player.play(displayedSongs, from: displayedSongs.firstIndex(where: { $0.videoId == song.videoId }) ?? i, source: collectionSource)
                            }
                        }
                    }
                    .padding(.horizontal)
                }
            }
        }
    }

    @ToolbarContentBuilder
    private var collectionToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigationBarTrailing) {
            if let page {
                let saved = library.isSaved(browseId)
                Button(role: saved ? .destructive : nil) {
                    Haptics.impact(.light)
                    library.toggleSaved(
                        SavedCollection(
                            browseId: browseId,
                            title: albumTitle,
                            subtitle: page.subtitle,
                            thumbnailUrl: headerArtworkURL
                        )
                    )
                } label: {
                    Image(systemName: "music.pages")
                        .foregroundStyle(saved ? AppTheme.destructive : AppTheme.primaryText)
                }
                .tint(saved ? AppTheme.destructive : AppTheme.accent)
                .accessibilityLabel(saved ? "Remove From Library" : "Save To Library")

                Menu {
                    Button {
                        player.addToQueue(page.songs)
                    } label: {
                        Label("Add To Queue", systemImage: "text.append")
                    }
                    if musicBrainzRuntime.isEnabled, BrowseType.of(browseId) == .album {
                        Button {
                            openMusicBrainzAlbumDetails(page)
                        } label: {
                            Label("Release Details", systemImage: "info.circle")
                        }
                        Button {
                            openMusicBrainzAlbumEditions(page)
                        } label: {
                            Label("Compare Editions", systemImage: "square.stack")
                        }
                    }
                    ShareLink(item: shareURL) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .accessibilityLabel("More Options")
                }
            }
        }
    }

    private func resolveITunesCover() async {
        let isAlbum = BrowseType.of(browseId) == .album
        let first = page?.songs.first
        let title: String
        let artist: String
        if isAlbum {
            title = albumTitle.isEmpty ? (first?.albumName ?? first?.title ?? "") : albumTitle
            artist = albumArtist.isEmpty ? (first?.artist ?? "") : albumArtist
        } else {
            guard let first else { return }
            title = first.title
            artist = first.artist
        }
        guard !title.isEmpty else { return }
        let request = SearchITunesArtworkRequest(kind: isAlbum ? .album : .song, title: title, artist: artist)
        let resolved = await SearchITunesArtworkStore.shared.resolve(request)
        guard !Task.isCancelled else { return }
        itunesCoverURL = resolved
    }

    private func openMusicBrainzAlbumEditions(_ page: CollectionPage) {
        Task(priority: .userInitiated) {
            guard let engine = MusicBrainzRuntime.shared.engine else { return }
            let title = albumTitle
            let artist = page.songs.first?.artist ?? ""
            guard let resolution = try? await engine.resolver.resolveReleaseGroup(title: title, artist: artist, localID: browseId, priority: .userInitiated),
                  let destination = await MusicBrainzUIIntentRouter.destination(
                      for: .showAlbumEditions,
                      context: MusicBrainzUIContext(releaseGroupID: resolution.releaseGroup.id, releaseGroupTitle: resolution.releaseGroup.title),
                      engine: engine
                  ) else { return }
            openMusicBrainz?(destination)
        }
    }

    private func openMusicBrainzAlbumDetails(_ page: CollectionPage) {
        Task(priority: .userInitiated) {
            guard let engine = MusicBrainzRuntime.shared.engine else { return }
            let title = albumTitle
            let artist = page.songs.first?.artist ?? ""
            guard let resolution = try? await engine.resolver.resolveReleaseGroup(title: title, artist: artist, localID: browseId, priority: .userInitiated) else { return }
            openMusicBrainz?(.releaseGroup(id: resolution.releaseGroup.id, title: resolution.releaseGroup.title))
        }
    }

    private func applyPage(_ nextPage: CollectionPage) {
        page = nextPage
        let title = albumTitle
        if BrowseType.of(browseId) == .album {
            motionTarget = .album(browseId: browseId, title: title, songs: nextPage.songs)
        } else if let key = MotionArtworkPolicy.albumKey(albumId: browseId) {
            motionTarget = MotionArtworkTarget(keys: [key], title: title)
        } else {
            motionTarget = nil
        }
        cachedDurationText = collectionLengthText(nextPage.songs)
    }

    private func collectionLengthText(_ songs: [Song]) -> String {
        let totalMs = songs.reduce(Int64(0)) { $0 + $1.durationMs }
        guard totalMs > 0 else { return "" }
        return formatTime(Double(totalMs) / 1000)
    }

    private static func discSections(_ songs: [Song]) -> [(disc: Int, songs: [Song])] {
        let grouped = Dictionary(grouping: songs) { $0.discNumber ?? 1 }
        return grouped.keys.sorted().map { disc in (disc, grouped[disc] ?? []) }
    }

    private func load(forceRefresh: Bool = false) async {
        guard !loading else { return }
        if !forceRefresh, page == nil, let cached = await MusicRepository.cachedCollection(browseId, allowStale: true) {
            applyPage(cached.page)
            structuredError = nil
            if cached.isFresh { return }
        }
        loading = true
        defer { loading = false }

        let online = await NetworkMonitor.shared.isOnline
        guard online else {
            if page == nil { structuredError = .offline }
            return
        }

        do {
            let fetched = try await MusicRepository.collection(browseId, forceRefresh: forceRefresh)
            applyPage(fetched)
            structuredError = nil
        } catch {
            if page == nil {
                structuredError = StructuredNetworkError.from(error)
            }
        }
    }

    private func extractHeaderTint(from urlString: String?) async {
        guard artworkColors else {
            headerTint = nil
            return
        }
        headerTint = await ArtworkColorExtractor.shared.dominantColor(forArtwork: urlString)
    }
}
