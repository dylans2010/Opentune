import OpenTuneCore
import SwiftUI

struct CollectionView: View {
    @PlayerHandle private var player
    @EnvironmentObject private var library: Library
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
    @State private var motionEditor = MotionArtworkEditorModel()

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

    private var searchPrompt: String {
        let name = (page?.title.isEmpty == false ? page?.title : initialTitle) ?? ""
        return name.isEmpty ? "Search playlist" : "Search \(name)"
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                if let page {
                    DetailHeader(
                        cover: {
                            if let motionTarget {
                                MotionArtworkView(albumKeys: motionTarget.keys, staticURL: page.thumbnailUrl, size: Art.header, corner: 14)
                            } else {
                                Artwork(url: page.thumbnailUrl, size: Art.header, corner: 14)
                            }
                        },
                        title: page.title.isEmpty ? initialTitle : page.title,
                        subtitle: page.subtitle,
                        countText: songCount(page.songs.count),
                        durationText: cachedDurationText,
                        isExplicit: BrowseType.of(browseId) == .album && page.songs.contains { $0.isExplicit == true },
                        showsDownload: true,
                        allDownloaded: !page.songs.isEmpty && page.songs.allSatisfy { library.isDownloaded($0) },
                        isEmpty: page.songs.isEmpty,
                        playTint: artworkColors ? AppTheme.adaptiveTint(from: headerTint) : AppTheme.accent,
                        onPlay: { player.play(page.songs) },
                        onShuffle: { player.play(page.songs.shuffled()) },
                        onDownload: {
                            library.downloadAll(page.songs, batchTitle: page.title.isEmpty ? initialTitle : page.title)
                            downloadedAllBanner = true
                        }
                    )

                    MotionArtworkStatusLabel(model: motionEditor)

                    if downloadedAllBanner {
                        Label("Download queued", systemImage: "arrow.down.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.textAccent)
                            .padding(.bottom, AppSpacing.sm)
                    }

                    if displayedSongs.isEmpty {
                        EmptyState(
                            systemImage: searchText.isEmpty ? "music.note.list" : "magnifyingglass",
                            title: searchText.isEmpty ? "No tracks available" : "No matching songs",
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
                                            player.play(displayedSongs, from: displayedSongs.firstIndex(where: { $0.videoId == song.videoId }) ?? i)
                                        }
                                    }
                                }
                                .padding(.horizontal)
                            }
                        }
                    }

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
                    LoadingState(message: "Loading collection…")
                }
            }
        }
        .playlistBackdrop(page?.thumbnailUrl)
        .searchable(text: $searchText, prompt: Text(searchPrompt))
        .bottomScrollClearance()
        .navigationTitle(page == nil ? (initialTitle ?? "") : "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                if let page {
                    let saved = library.isSaved(browseId)
                    Button {
                        Haptics.impact(.light)
                        library.toggleSaved(
                            SavedCollection(
                                browseId: browseId,
                                title: page.title.isEmpty ? (initialTitle ?? "") : page.title,
                                subtitle: page.subtitle,
                                thumbnailUrl: page.thumbnailUrl
                            )
                        )
                    } label: {
                        Image(systemName: saved ? "heart.fill" : "heart")
                            .foregroundStyle(saved ? AppTheme.textAccent : AppTheme.primaryText)
                    }
                    .accessibilityLabel(saved ? "Remove from library" : "Save to library")

                    Menu {
                        Button {
                            player.addToQueue(page.songs)
                        } label: {
                            Label("Add to queue", systemImage: "text.append")
                        }
                        ShareLink(item: shareURL) {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                        if let motionTarget {
                            Section {
                                MotionArtworkMenuItems(model: motionEditor, target: motionTarget)
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .accessibilityLabel("More options")
                    }
                }
            }
        }
        .task {
            if page == nil {
                await load()
            }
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
        .task(id: page?.thumbnailUrl) {
            await extractHeaderTint(from: page?.thumbnailUrl)
        }
        .motionArtworkEditor(motionEditor, target: motionTarget)
    }

    private func applyPage(_ nextPage: CollectionPage) {
        page = nextPage
        let title = nextPage.title.isEmpty ? (initialTitle ?? "") : nextPage.title
        motionTarget = BrowseType.of(browseId) == .album ? .album(browseId: browseId, title: title, songs: nextPage.songs) : nil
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

struct ArtistView: View {
    @PlayerHandle private var player
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var status: NowPlayingStatus
    @Environment(\.openRoute) private var openRoute
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("appearance.artworkColors") private var artworkColors = true

    let browseId: String

    @State private var page: ArtistPage?
    @State private var loading = false
    @State private var structuredError: StructuredNetworkError?
    @State private var headerTint: Color?
    @State private var headerSecondaryTint: Color?
    @State private var headerCollapsed = false
    @State private var aboutExpanded = false
    @ScaledMetric(relativeTo: .subheadline) private var shelfCardWidth: CGFloat = 140

    private var shareURL: URL {
        URL(string: "https://music.youtube.com/channel/\(browseId)")!
    }

    /// Full-viewport immersive header height; taller on regular size class.
    private var headerHeight: CGFloat { sizeClass == .regular ? 560 : 460 }

    /// The artist's queue is current when the playing/paused track is one of
    /// this artist's Top songs.
    private var isArtistCurrent: Bool {
        guard let page, let currentId = status.currentId else { return false }
        return page.songs.contains { $0.videoId == currentId }
    }

    private var isArtistPlaying: Bool { isArtistCurrent && status.isPlaying }

    private var isFollowed: Bool { library.isSavedArtist(browseId) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let page {
                    ArtistHeaderView(
                        page: page,
                        browseId: browseId,
                        headerHeight: headerHeight,
                        artworkColors: artworkColors,
                        headerTint: headerTint
                    )

                    if !page.songs.isEmpty {
                        artistActionBar(page)

                        HStack {
                            SectionTitle(title: "Top songs")
                            if let more = page.moreSongsBrowseId {
                                Button("All") {
                                    openRoute?(.collection(browseId: more, title: page.name))
                                }
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppTheme.textAccent)
                            }
                        }
                        .padding(.horizontal)
                        .padding(.top, AppSpacing.sm)

                        LazyVStack(spacing: 10) {
                            ForEach(page.songs.indexed) { entry in
                                let i = entry.index
                                let song = entry.song
                                SongRow(song: song, number: i + 1, subtitle: popularSubtitle(for: song), showsArtworkWithNumber: true) {
                                    player.play(page.songs, from: i)
                                }
                            }
                        }
                        .padding(.horizontal)
                        .padding(.top, AppSpacing.xs)
                    }

                    ForEach(page.shelves) { shelf in
                        VStack(alignment: .leading, spacing: AppSpacing.sm) {
                            SectionTitle(title: shelf.title)
                                .padding(.horizontal)
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(alignment: .top, spacing: 14) {
                                    ForEach(shelf.items) { item in
                                        // Tap gesture, not a Button: a Button
                                        // claims the touch and fights the
                                        // parent vertical scroller over
                                        // tap-vs-drag, which starved
                                        // horizontal scrolling. onTapGesture
                                        // only fires on a clean tap, so a
                                        // drag belongs to the scroller.
                                        ShelfCard(item: item, width: shelfCardWidth)
                                            .contentShape(Rectangle())
                                            .onTapGesture {
                                                Haptics.selection()
                                                if let id = item.browseId {
                                                    openRoute?(.of(browseId: id, title: item.title))
                                                } else if let s = item.song {
                                                    player.play([s])
                                                }
                                            }
                                    }
                                }
                            }
                            .contentMargins(.horizontal, 16, for: .scrollContent)
                        }
                        .padding(.top, AppSpacing.lg)
                    }

                    if let d = page.description, !d.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            SectionTitle(title: "About")
                            Text(d)
                                .font(.footnote)
                                .foregroundStyle(AppTheme.subtle)
                                .lineLimit(aboutExpanded ? nil : 8)
                            // ~8 lines at footnote size; only offer expansion
                            // when the text is long enough to be truncated.
                            if d.count > 400 {
                                Button(aboutExpanded ? "Show less" : "Show more") {
                                    Haptics.selection()
                                    withAnimation { aboutExpanded.toggle() }
                                }
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppTheme.textAccent)
                                .accessibilityLabel(aboutExpanded ? "Show less of the artist description" : "Show more of the artist description")
                            }
                        }
                        .padding(.horizontal)
                        .padding(.top, AppSpacing.lg)
                    }
                } else if let structuredError {
                    if structuredError == .offline {
                        OfflineState { Task { await load() } }
                    } else {
                        ErrorState(message: structuredError.userMessage) { Task { await load() } }
                    }
                } else {
                    LoadingState(message: "Loading artist…")
                }
            }
            .padding(.bottom, AppSpacing.lg)
        }
        .ignoresSafeArea(edges: page == nil ? [] : .top)
        .background {
            ArtistBackdropBoost(
                tint: artworkColors ? headerTint : nil,
                secondaryTint: artworkColors ? headerSecondaryTint : nil
            )
        }
        .navigationTitle(headerCollapsed ? (page?.name ?? "") : "")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbarBackgroundVisibility(headerCollapsed ? .visible : .hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button {
                    Haptics.selection()
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(AppTheme.primaryText)
                        .frame(width: 36, height: 36)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .liquidGlass(in: Circle(), interactive: true)
                .accessibilityLabel("Back")
            }
            if let page {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        ShareLink(item: shareURL) {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                        Button {
                            toggleFollow(page: page)
                        } label: {
                            Label(
                                isFollowed ? "Unfollow" : "Follow",
                                systemImage: isFollowed ? "person.fill.checkmark" : "person.badge.plus"
                            )
                        }
                        Button {
                            Task { await load(forceRefresh: true) }
                        } label: {
                            Label("Refresh", systemImage: "arrow.clockwise")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(AppTheme.primaryText)
                            .frame(width: 36, height: 36)
                            .contentShape(Circle())
                    }
                    .liquidGlass(in: Circle(), interactive: true)
                    .accessibilityLabel("Artist options")
                }
            }
        }
        // Coarse threshold only: the outer view needs to know when the
        // header has collapsed, not the continuous offset. Writing only on
        // a threshold crossing keeps this view from rebuilding on every
        // scroll tick; the continuous parallax math lives in
        // ArtistHeaderView, whose own state invalidates only the header.
        .onScrollGeometryChange(for: Bool.self, of: { $0.contentOffset.y > headerHeight * 0.4 }) { _, newValue in
            if headerCollapsed != newValue { headerCollapsed = newValue }
        }
        .task {
            if page == nil {
                await load()
            }
        }
        .task(id: page?.thumbnailUrl) {
            await extractHeaderPalette(from: page?.thumbnailUrl)
        }
        .bottomScrollClearance()
    }

/// Immersive artist header. Owns its own scroll observation so the parallax
/// and fade math invalidates only the header — the previous full-body
/// `@State scrollOffset` rebuilt the whole ArtistView (shelves included) on
/// every vertical scroll tick, which starved horizontal shelf gestures.
private struct ArtistHeaderView: View {
    let page: ArtistPage
    let browseId: String
    let headerHeight: CGFloat
    let artworkColors: Bool
    let headerTint: Color?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scrollOffset: CGFloat = 0

    var body: some View {
        let tint = artworkColors ? AppTheme.adaptiveTint(from: headerTint) : AppTheme.accent
        let overscroll = max(0, -scrollOffset)
        let scrolled = max(0, scrollOffset)
        let fade = min(1, scrolled / headerHeight)
        return ZStack(alignment: .bottom) {
            MotionArtworkView(
                artistKeys: MotionArtworkPolicy.artistKeys(browseId: browseId, name: page.name),
                staticURL: page.thumbnailUrl,
                size: Art.player,
                corner: 0
            )
            .aspectRatio(contentMode: .fill)
            .frame(maxWidth: .infinity)
            // Taller than the header (bottom-anchored, cropped by the header)
            // so the parallax offset never exposes a gap at the top edge.
            .frame(height: headerHeight + 160)
            .clipped()
            .scaleEffect(reduceMotion ? 1 : 1 + min(0.25, overscroll / headerHeight), anchor: .center)
            .offset(y: reduceMotion ? 0 : scrolled * 0.25)
            .opacity(1 - fade * 0.35)

            // Top scrim so the glass navigation controls stay readable.
            VStack(spacing: 0) {
                LinearGradient(
                    colors: [.black.opacity(0.35), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 140)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Bottom dissolve into the artwork-derived backdrop.
            VStack(spacing: 0) {
                Spacer()
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: tint.opacity(0.25), location: 0.45),
                        .init(color: AppTheme.background, location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 220)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Light-mode legibility scrim: the dissolve above fades to the
            // (light) page background right where the white name and
            // listener count sit, so without this the text washes out over
            // light artwork. Dark mode already dissolves to a dark
            // background, so no scrim is needed there. Kept deliberately
            // lighter than the previous 0.55 hold — the name and count both
            // carry a text shadow, which does most of the work now.
            if colorScheme == .light {
                VStack(spacing: 0) {
                    Spacer()
                    LinearGradient(
                        stops: [
                            .init(color: .black.opacity(0.38), location: 0),
                            .init(color: .black.opacity(0.38), location: 0.65),
                            .init(color: .black.opacity(0.18), location: 0.88),
                            .init(color: .clear, location: 1),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 180)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            VStack(spacing: 6) {
                Text(page.name ?? "")
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(Color.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .accessibilityAddTraits(.isHeader)
                    .shadow(color: .black.opacity(0.45), radius: 6, y: 2)
                if let listeners = page.monthlyListenerCount ?? page.subscriberCountText {
                    Text(listeners)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.white.opacity(0.85))
                        .multilineTextAlignment(.center)
                        .shadow(color: .black.opacity(0.45), radius: 4, y: 1)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal)
            .padding(.bottom, 28)
        }
        .frame(height: headerHeight)
        .clipped()
        .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.y }) { _, newValue in
            scrollOffset = newValue
        }
    }
}

    private func artistActionBar(_ page: ArtistPage) -> some View {
        let tint = artworkColors ? AppTheme.adaptiveTint(from: headerTint) : AppTheme.accent
        return HStack(spacing: AppSpacing.lg) {
            IconActionButton(title: "Shuffle", systemImage: "shuffle", compact: true) {
                player.play(page.songs.shuffled())
            }
            .disabled(page.songs.isEmpty)

            Button {
                Haptics.impact(.light)
                if isArtistCurrent {
                    player.toggle()
                } else {
                    player.play(page.songs)
                }
            } label: {
                Label(isArtistPlaying ? "Pause" : "Play", systemImage: isArtistPlaying ? "pause.fill" : "play.fill")
                    .font(.headline)
                    .foregroundStyle(Color.white)
                    .frame(minWidth: 120)
                    .frame(height: 44)
            }
            .buttonStyle(.plain)
            .liquidGlassButton(prominent: true, tint: tint)
            .disabled(page.songs.isEmpty)
            .accessibilityLabel(isArtistPlaying ? "Pause" : "Play")

            IconActionButton(
                title: isFollowed ? "Following" : "Follow",
                systemImage: isFollowed ? "person.fill.checkmark" : "person.badge.plus",
                compact: true
            ) {
                toggleFollow(page: page)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, AppSpacing.md)
    }

    /// Popular secondary line: real local play counts when the user has
    /// played the song, otherwise the artist/duration metadata. Counts come
    /// from `Library.playCounts` (local listening only); the catalogue
    /// provides no play counts, and none are fabricated.
    private func popularSubtitle(for song: Song) -> String {
        let plays = library.playCount(for: song.videoId)
        if plays > 0 {
            let duration = song.durationText.map { " • \($0)" } ?? ""
            return "\(plays) play\(plays == 1 ? "" : "s")\(duration)"
        }
        return [song.artist, song.durationText].compactMap { $0 }.joined(separator: " • ")
    }

    private func toggleFollow(page: ArtistPage) {
        Haptics.impact(.light)
        library.toggleSavedArtist(SavedArtist(
            browseId: browseId,
            name: page.name ?? "",
            thumbnailUrl: page.thumbnailUrl
        ))
    }

    private func load(forceRefresh: Bool = false) async {
        guard !loading else { return }
        if !forceRefresh, page == nil, let cached = await MusicRepository.cachedArtist(browseId, allowStale: true) {
            page = cached.page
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
            page = try await MusicRepository.artist(browseId, forceRefresh: forceRefresh)
            structuredError = nil
        } catch {
            if page == nil {
                structuredError = StructuredNetworkError.from(error)
            }
        }
    }

    private func extractHeaderPalette(from urlString: String?) async {
        guard artworkColors else {
            headerTint = nil
            headerSecondaryTint = nil
            return
        }
        async let dominant = ArtworkColorExtractor.shared.dominantColor(forArtwork: urlString)
        async let secondary = ArtworkColorExtractor.shared.secondaryColor(forArtwork: urlString)
        headerTint = await dominant
        headerSecondaryTint = await secondary
    }
}

/// Artist backdrop: dominant + secondary artwork tints dissolving into the
/// app background, following the `ArtworkBackdrop` pattern in
/// `LiquidGlass.swift` (same cached extraction, no extra image analysis
/// during rendering). Parameterised on the two tints so playlist and other
/// `ArtworkBackdrop` call sites are untouched.
private struct ArtistBackdropBoost: View {
    let tint: Color?
    let secondaryTint: Color?

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            AppTheme.background
            if !reduceTransparency {
                let strength = colorScheme == .dark ? 1.0 : 0.68
                if let secondaryTint {
                    RadialGradient(
                        colors: [secondaryTint.opacity(0.38 * strength), .clear],
                        center: .topTrailing,
                        startRadius: 0,
                        endRadius: 480
                    )
                }
                if let tint {
                    LinearGradient(
                        stops: [
                            .init(color: tint.opacity(0.50 * strength), location: 0),
                            .init(color: tint.opacity(0.32 * strength), location: 0.3),
                            .init(color: tint.opacity(0.16 * strength), location: 0.6),
                            .init(color: tint.opacity(0.05 * strength), location: 0.85),
                            .init(color: tint.opacity(0), location: 1),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
            }
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.45), value: tint)
    }
}
