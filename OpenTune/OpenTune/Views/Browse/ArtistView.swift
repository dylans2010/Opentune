import OpenTuneCore
import SwiftUI

struct ArtistView: View {
    @PlayerHandle private var player
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var status: NowPlayingStatus
    @ObservedObject private var musicBrainzRuntime = MusicBrainzRuntime.shared
    @Environment(\.openRoute) private var openRoute
    @Environment(\.openLibraryDestination) private var openLibraryDestination
    @Environment(\.openMusicBrainz) private var openMusicBrainz
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var sizeClass
    @AppStorage("appearance.artworkColors") private var artworkColors = true

    let browseId: String
    var suppressesCustomBackButton = false

    @State private var page: ArtistPage?
    @State private var metadata: ArtistMetadata?
    @State private var hasArtistStats = false
    @State private var insights: ArtistInsights?
    /// RecommendationKit suggestions seeded by the artist's top track.
    @State private var relatedSongs: [Song] = []
    /// RecommendationKit `.relatedArtists` results grouped to distinct artists.
    @State private var similarArtists: [SimilarArtistEntry] = []

    private var artistSource: PlaybackSource {
        .route(title: page?.name ?? "", icon: "music.mic", route: .artist(browseId: browseId))
    }
    @State private var loading = false
    @State private var structuredError: StructuredNetworkError?
    @State private var headerTint: Color?
    @State private var headerSecondaryTint: Color?
    @State private var headerCollapsed = false
    @State private var aboutExpanded = false
    @ScaledMetric(relativeTo: .subheadline) private var shelfCardWidth: CGFloat = 148

    /// Hi-res provider photography (Spotify oEmbed via MusicBrainz identity)
    /// preferred over the catalog thumbnail — never fabricated.
    private var heroImageURL: String? {
        metadata?.imageURL ?? page?.thumbnailUrl
    }

    /// Liked songs genuinely credited to this artist — matched by browseId
    /// first, then normalized artist-name equality on credits.
    private var likedArtistSongs: [Song] {
        guard let name = page?.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return [] }
        let normalized = FuzzyMatcher.normalize(name)
        return library.liked.filter { song in
            if song.artistId == browseId { return true }
            return song.creditedArtists.contains { FuzzyMatcher.normalize($0.name) == normalized }
        }
    }

    /// Normalized-name matcher shared by every "by this artist" library
    /// computation — browseId first, credited-artist equality second.
    private func isArtistSong(_ song: Song) -> Bool {
        guard let name = page?.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return false }
        if song.artistId == browseId { return true }
        let normalized = FuzzyMatcher.normalize(name)
        return song.creditedArtists.contains { FuzzyMatcher.normalize($0.name) == normalized }
    }

    /// Downloaded tracks credited to this artist (real library state).
    private var downloadedArtistSongs: [DownloadedSong] {
        library.downloads.filter { isArtistSong($0.song) }
    }

    /// User playlists containing at least one track by this artist.
    private var playlistsWithArtist: [LocalPlaylist] {
        library.playlists.filter { $0.songs.contains(where: isArtistSong) }
    }

    private var shareURL: URL {
        URL(string: "https://music.youtube.com/channel/\(browseId)")!
    }

    private var headerHeight: CGFloat { sizeClass == .regular ? 500 : 400 }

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
                    artistContent(page)
                    AdKitPlacementSlot(placement: .artistBrowsing, adType: .native)
                } else if let structuredError {
                    if structuredError == .offline {
                        OfflineState { Task { await load() } }
                            .padding(.top, 80)
                    } else {
                        ErrorState(message: structuredError.userMessage) { Task { await load() } }
                            .padding(.top, 80)
                    }
                } else {
                    LoadingState(message: "Loading Artist…")
                        .padding(.top, 100)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, AppSpacing.lg)
            .topOverscrollClamped()
        }
        .ignoresSafeArea(edges: page == nil ? [] : .top)
        .background {
            ArtistBackdropBoost(
                tint: artworkColors ? headerTint : nil,
                secondaryTint: artworkColors ? headerSecondaryTint : nil
            )
        }
        .navigationTitle(headerCollapsed ? (page?.name ?? "") : "")
        .screenshotShareContext(page.map { .artist(name: $0.name ?? "", imageURL: $0.thumbnailUrl, songs: $0.songs) })
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbarBackgroundVisibility(headerCollapsed ? .visible : .hidden, for: .navigationBar)
        .toolbar {
            artistToolbar
        }
        .onScrollGeometryChange(for: Bool.self, of: { $0.contentOffset.y > headerHeight * 0.45 }) { _, newValue in
            if headerCollapsed != newValue { headerCollapsed = newValue }
        }
        .task {
            if page == nil {
                await load()
            }
        }
        .task(id: heroImageURL) {
            await extractHeaderPalette(from: heroImageURL)
        }
        .task(id: page?.name) {
            await loadMetadata()
            await loadArtistStatsFlag()
            await loadRecommendations()
        }
        .bottomScrollClearance()
    }

    @ToolbarContentBuilder
    private var artistToolbar: some ToolbarContent {
        if !suppressesCustomBackButton {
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
        }
        if let page {
            ToolbarItem(placement: .navigationBarTrailing) {
                artistOptionsMenu(page)
            }
        }
    }

    private func artistOptionsMenu(_ page: ArtistPage) -> some View {
        Menu {
            ShareLink(item: shareURL) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
            Button(role: isFollowed ? .destructive : nil) {
                toggleFollow(page: page)
            } label: {
                Label(
                    isFollowed ? "Remove from Library" : "Add to Library",
                    systemImage: "music.pages"
                )
            }
            .tint(isFollowed ? AppTheme.destructive : AppTheme.accent)
            Button {
                openRoute?(.concerts(artistName: page.name ?? "", artistId: browseId))
            } label: {
                Label("Concerts", systemImage: "calendar")
            }
            if musicBrainzRuntime.isEnabled {
                Button {
                    openMusicBrainzArtist(page, discography: false)
                } label: {
                    Label("Artist Information", systemImage: "info.circle")
                }
                Button {
                    openMusicBrainzArtist(page, discography: true)
                } label: {
                    Label("Artist Discography", systemImage: "music.note.list")
                }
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

    @ViewBuilder
    private func artistContent(_ page: ArtistPage) -> some View {
        ArtistHeaderView(
            page: page,
            browseId: browseId,
            headerHeight: headerHeight,
            artworkColors: artworkColors,
            headerTint: headerTint,
            imageURLOverride: metadata?.imageURL,
            metadata: metadata
        )

        artistActionBar(page)

        artistSpotlightSection(page)

        likedSongsCard(page)

        artistListeningCard(page)

        if !page.songs.isEmpty {
            topSongsSection(page)
        }

        spotifyChartSection(page)

        yourTopSongsSection(page)

        ForEach(page.shelves) { shelf in
            artistShelfSection(shelf)
        }

        relatedTracksSection(page)

        similarArtistsSection(page)

        featuredArtistsSection(page)

        artistGenresSection()

        libraryFootprintCard(page)

        artistStatsLink(page)

        artistFactsSection()

        artistExternalLinks()

        if let description = page.description, !description.isEmpty {
            aboutSection(description)
        }
    }

    // MARK: - Provider statistics surfaced as cards

    /// Real provider numbers at the top of the page — Monthly Listeners,
    /// followers, chart rank, top-track streams, release count and the number
    /// of songs this page lists. A cell is only drawn when its provider value
    /// exists, so nothing is estimated.
    @ViewBuilder
    private func artistSpotlightSection(_ page: ArtistPage) -> some View {
        let cells = spotlightCells(page)
        if cells.count >= 2 {
            VStack(alignment: .leading, spacing: AppSpacing.sm) {
                SectionTitle(title: "Numbers")
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 96), spacing: AppSpacing.sm)],
                    alignment: .leading,
                    spacing: AppSpacing.sm
                ) {
                    ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                        VStack(spacing: 3) {
                            Text(cell.value)
                                .font(.headline.weight(.bold))
                                .foregroundStyle(AppTheme.primaryText)
                                .lineLimit(1)
                                .minimumScaleFactor(0.55)
                            Text(cell.label)
                                .font(.caption2)
                                .foregroundStyle(AppTheme.tertiaryText)
                                .textCase(.uppercase)
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, AppSpacing.sm)
                        .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous))
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, AppSpacing.sm)
        }
    }

    /// The spotlight cells that have a real provider value behind them.
    private func spotlightCells(_ page: ArtistPage) -> [(value: String, label: String)] {
        let spotifyOn = FeatureFlags.isEnabled(FeatureFlags.spotifyArtistStats)
        var cells: [(value: String, label: String)] = []
        if spotifyOn, let monthly = metadata?.spotifyMonthlyListeners {
            cells.append((ArtistMetadata.formattedAudience(monthly), "Monthly Listeners"))
        }
        if spotifyOn, let followers = metadata?.spotifyFollowers {
            cells.append((ArtistMetadata.formattedAudience(followers), "Followers"))
        }
        if spotifyOn, let rank = metadata?.spotifyWorldRank {
            cells.append(("#\(rank)", "World rank"))
        }
        if spotifyOn, let top = topSpotifyStreams {
            cells.append((ArtistMetadata.formattedPlaycount(top), "Top track streams"))
        }
        let releases = catalogReleases.count
        if releases > 0 {
            cells.append(("\(releases)", releases == 1 ? "Release" : "Releases"))
        }
        if !page.songs.isEmpty {
            cells.append(("\(page.songs.count)", "Songs here"))
        }
        return cells
    }

    /// Highest stream count across the artist's Spotify top tracks.
    private var topSpotifyStreams: Int64? {
        metadata?.topTrackPlaycounts.map(\.playcount).max()
    }

    /// Albums and singles the artist page lists, from its own shelves.
    private var catalogReleases: [ShelfItem] {
        guard let page else { return [] }
        var seen = Set<String>()
        var releases: [ShelfItem] = []
        for shelf in page.shelves {
            for item in shelf.items where item.type == .album {
                guard let id = item.browseId ?? item.videoId, seen.insert(id).inserted else { continue }
                releases.append(item)
            }
        }
        return releases
    }

    /// Spotify's own per-track stream counts, ranked 1...n. Each row plays the
    /// matching catalog song when the artist page lists it.
    @ViewBuilder
    private func spotifyChartSection(_ page: ArtistPage) -> some View {
        let tracks = (metadata?.topTrackPlaycounts ?? []).prefix(5)
        if FeatureFlags.isEnabled(FeatureFlags.spotifyArtistStats), !tracks.isEmpty {
            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                SectionTitle(title: "Spotify streams", strapline: "Provider counts for the top tracks")
                VStack(spacing: 0) {
                    ForEach(Array(tracks.enumerated()), id: \.offset) { index, track in
                        HStack(spacing: AppSpacing.md) {
                            Text("\(index + 1)")
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .foregroundStyle(AppTheme.tertiaryText)
                                .frame(width: 22, alignment: .trailing)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(track.title)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(AppTheme.primaryText)
                                    .lineLimit(1)
                                Text("\(ArtistMetadata.formattedPlaycount(track.playcount)) streams")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.subtle)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            if songForSpotifyTrack(track, in: page) != nil {
                                Image(systemName: "play.fill")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(AppTheme.textAccent)
                            }
                        }
                        .padding(.horizontal, AppSpacing.md)
                        .frame(minHeight: 48)
                        .contentShape(Rectangle())
                        .onTapGesture { playSpotifyTrack(track, in: page) }
                        if index < tracks.count - 1 {
                            Divider().padding(.leading, AppSpacing.md + 34)
                        }
                    }
                }
                .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous))
            }
            .padding(.horizontal, 16)
            .padding(.top, AppSpacing.lg)
        }
    }

    /// Catalog song that matches a Spotify top track by normalized title.
    private func songForSpotifyTrack(_ track: SpotifyTrackPlay, in page: ArtistPage) -> Song? {
        page.songs.first {
            MotionArtworkPolicy.normalize(TrackNameCleaner.clean(title: $0.title, artist: $0.artist).title) == track.normalizedTitle
        }
    }

    private func playSpotifyTrack(_ track: SpotifyTrackPlay, in page: ArtistPage) {
        guard let song = songForSpotifyTrack(track, in: page) else { return }
        Haptics.selection()
        player.play([song], source: artistSource)
    }

    /// Guests credited on the page's tracks, de-duplicated, excluding the
    /// artist itself.
    private func featuredGuests(_ page: ArtistPage) -> [(name: String, browseId: String?)] {
        let own = FuzzyMatcher.normalize(page.name ?? "")
        var seen = Set<String>()
        var guests: [(name: String, browseId: String?)] = []
        for song in page.songs {
            for credit in song.creditedArtists {
                let key = FuzzyMatcher.normalize(credit.name)
                guard !key.isEmpty, key != own, seen.insert(key).inserted else { continue }
                guests.append((credit.name, credit.browseId))
            }
        }
        return guests
    }

    /// Guests credited on this artist's tracks — real credit data, only
    /// resolved to an artist page when the credit carries a browseId.
    @ViewBuilder
    private func featuredArtistsSection(_ page: ArtistPage) -> some View {
        let guests = featuredGuests(page)
        if !guests.isEmpty {
            VStack(alignment: .leading, spacing: AppSpacing.sm) {
                SectionTitle(title: "Featured on this artist's songs")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(guests.prefix(12).enumerated()), id: \.offset) { _, guest in
                            Button {
                                Haptics.selection()
                                if let id = guest.browseId, !id.isEmpty {
                                    openRoute?(.artist(browseId: id))
                                }
                            } label: {
                                Label(guest.name, systemImage: "music.mic")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(AppTheme.primaryText)
                                    .padding(.horizontal, 12)
                                    .frame(height: 34)
                            }
                            .buttonStyle(.plain)
                            .disabled(guest.browseId?.isEmpty ?? true)
                            .liquidGlass(in: Capsule())
                            .accessibilityLabel("Open \(guest.name)")
                        }
                    }
                }
                .contentMargins(.horizontal, 16, for: .scrollContent)
            }
            .padding(.top, AppSpacing.lg)
        }
    }

    /// Cross-provider facts — Spotify audience stats, MusicBrainz identity.
    /// Every row renders only when a provider actually returned the value;
    /// each fact is labeled with its source so nothing reads as a guess.
    @ViewBuilder
    private func artistFactsSection() -> some View {
        let spotifyOn = FeatureFlags.isEnabled(FeatureFlags.spotifyArtistStats)
        let rows: [(label: String, value: String, source: String?)] = [
            (spotifyOn ? metadata?.spotifyMonthlyListeners : nil).map {
                ("Monthly Listeners", ArtistMetadata.formattedAudience($0), "Spotify")
            },
            (spotifyOn ? metadata?.spotifyFollowers : nil).map {
                ("Followers", ArtistMetadata.formattedAudience($0), "Spotify")
            },
            (spotifyOn ? metadata?.spotifyWorldRank : nil).map {
                ("World rank", "#\($0)", "Spotify")
            },
            metadata?.artistType.map { ("Artist type", $0, "Music metadata") },
            metadata?.origin.map { ("Origin", $0, "Music metadata") },
            metadata?.activeYears.map {
                (metadata?.artistType == "Person" ? "Born" : "Active", $0, "Music metadata")
            },
            metadata?.gender.map { ("Gender", $0, "Music metadata") },
            metadata?.canonicalName.map { ("Canonical name", $0, "Music metadata") },
            metadata?.disambiguation.map { ("Also known as", $0, "Music metadata") },
            (metadata?.aliases.isEmpty == false ? metadata?.aliases.joined(separator: ", ") : nil)
                .map { ("Aliases", $0, "Music metadata") }
        ].compactMap { $0 }
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: AppSpacing.sm) {
                SectionTitle(title: "Facts")
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                        HStack(spacing: AppSpacing.md) {
                            Text(row.label)
                                .font(.subheadline)
                                .foregroundStyle(AppTheme.subtle)
                            Spacer(minLength: 0)
                            Text(row.value)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppTheme.primaryText)
                                .lineLimit(1)
                            if let source = row.source {
                                Text(source)
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(AppTheme.tertiaryText)
                                    .textCase(.uppercase)
                            }
                        }
                        .padding(.horizontal, AppSpacing.md)
                        .frame(minHeight: 40)
                        if index < rows.count - 1 {
                            Divider()
                                .padding(.leading, AppSpacing.md)
                        }
                    }
                }
                .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous))
            }
            .padding(.horizontal, 16)
            .padding(.top, AppSpacing.lg)
        }
    }

    /// "You liked" card — real library data, only while the user has liked
    /// songs credited to this artist; opens the filtered liked collection.
    @ViewBuilder
    private func likedSongsCard(_ page: ArtistPage) -> some View {
        let liked = likedArtistSongs
        if !liked.isEmpty {
            Button {
                Haptics.selection()
                openLibraryDestination?(.localCollection(
                    title: "You liked",
                    subtitle: page.name ?? "",
                    songs: liked
                ))
            } label: {
                HStack(spacing: AppSpacing.md) {
                    ZStack(alignment: .bottomTrailing) {
                        Artwork(url: page.thumbnailUrl, size: Art.row, corner: 0, circle: true)
                            .frame(width: 44, height: 44)
                        Image(systemName: "heart.circle.fill")
                            .font(.footnote)
                            .foregroundStyle(AppTheme.accent)
                            .background(Circle().fill(AppTheme.background).padding(1.5))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("You liked")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(AppTheme.primaryText)
                        Text("\(liked.count) \(liked.count == 1 ? "song" : "songs") by \(page.name ?? "this artist")")
                            .font(.caption)
                            .foregroundStyle(AppTheme.subtle)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(AppTheme.subtle)
                }
                .padding(.horizontal, AppSpacing.md)
                .frame(minHeight: 64)
                .contentShape(Rectangle())
                .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous), interactive: true)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .padding(.bottom, AppSpacing.sm)
            .accessibilityLabel("Liked songs by \(page.name ?? "this artist"), \(liked.count) songs")
        }
    }

    /// Personal listening snapshot from Rewind data — plays, share of the
    /// user's library listening, first discovery and the recent trend.
    /// Renders only when real recorded plays exist.
    @ViewBuilder
    private func artistListeningCard(_ page: ArtistPage) -> some View {
        if let insights {
            VStack(alignment: .leading, spacing: AppSpacing.sm) {
                SectionTitle(title: "Your listening")
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        listeningStat(value: "\(insights.artist.plays)", label: "Plays")
                        listeningStat(value: insights.shareOfPlays.formatted(.percent.precision(.fractionLength(1))), label: "Of your plays")
                        listeningStat(
                            value: formatListeningTime(insights.artist.listenedMs),
                            label: "Listened"
                        )
                        if insights.firstSong != nil {
                            listeningStat(value: insights.artist.firstAt.formatted(.dateTime.month(.abbreviated).year()), label: "Since")
                        }
                    }
                    .padding(.vertical, AppSpacing.md)

                    if insights.monthly.count >= 2 {
                        ArtistListeningSparkline(buckets: insights.monthly.suffix(12))
                            .padding(.horizontal, AppSpacing.md)
                            .padding(.bottom, AppSpacing.sm)
                    }

                    if insights.recent.plays > 0 {
                        Divider().padding(.leading, AppSpacing.md)
                        HStack(spacing: AppSpacing.sm) {
                            Image(systemName: insights.recent.plays >= insights.previousRecent.plays ? "arrow.up.right" : "arrow.down.right")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(insights.recent.plays >= insights.previousRecent.plays ? AppTheme.textAccent : AppTheme.subtle)
                            Text("\(insights.recent.plays) plays recently")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(AppTheme.subtle)
                            Spacer(minLength: 0)
                            if let first = insights.firstSong {
                                Text("First heard: \(first.title)")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.tertiaryText)
                                    .lineLimit(1)
                            }
                        }
                        .padding(.horizontal, AppSpacing.md)
                        .padding(.vertical, AppSpacing.sm)
                    }
                }
                .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous))
            }
            .padding(.horizontal, 16)
            .padding(.bottom, AppSpacing.sm)
        }
    }

    private func listeningStat(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.headline.weight(.bold))
                .foregroundStyle(AppTheme.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label)
                .font(.caption2)
                .foregroundStyle(AppTheme.tertiaryText)
                .textCase(.uppercase)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func formatListeningTime(_ ms: Int64) -> String {
        let minutes = ms / 60_000
        if minutes >= 120 { return "\(minutes / 60)h \(minutes % 60)m" }
        if minutes > 0 { return "\(minutes)m" }
        return "<1m"
    }

    /// The user's own most-played tracks by this artist — Rewind's ranked
    /// favourites, playable when they resolve to a library/catalog song.
    @ViewBuilder
    private func yourTopSongsSection(_ page: ArtistPage) -> some View {
        if let insights, !insights.favourites.isEmpty {
            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                SectionTitle(title: "Your top songs")
                LazyVStack(spacing: 10) {
                    ForEach(Array(insights.favourites.prefix(5).enumerated()), id: \.element.id) { index, entry in
                        if let song = resolveFavourite(entry) {
                            SongRow(song: song, number: index + 1, subtitle: "\(entry.plays) plays") {
                                player.play([song], source: artistSource)
                            }
                        } else {
                            favouriteRow(entry, rank: index + 1)
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
            .padding(.top, AppSpacing.sm)
        }
    }

    /// Match a ranked favourite back to a real song for playback —
    /// library first (key order), then the artist page's own track list.
    private func resolveFavourite(_ entry: StatisticsRankedEntry) -> Song? {
        if let hit = library.allLibrarySongs.first(where: { $0.videoId == entry.key }) { return hit }
        if let hit = page?.songs.first(where: { $0.videoId == entry.key }) { return hit }
        return page?.songs.first { FuzzyMatcher.normalize($0.title) == FuzzyMatcher.normalize(entry.name) }
    }

    private func favouriteRow(_ entry: StatisticsRankedEntry, rank: Int) -> some View {
        HStack(spacing: AppSpacing.md) {
            Text("\(rank)")
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(AppTheme.tertiaryText)
                .frame(width: 22, alignment: .trailing)
            Artwork(url: entry.artwork, size: Art.row, corner: 8)
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(AppTheme.primaryText)
                    .lineLimit(1)
                Text("\(entry.plays) plays")
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// RecommendationKit `.relatedTracks` — songs similar to the artist's top
    /// track across the whole catalogue, excluding the artist's own.
    @ViewBuilder
    private func relatedTracksSection(_ page: ArtistPage) -> some View {
        if !relatedSongs.isEmpty {
            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                SectionTitle(title: "You may also like", strapline: "Because you listen to \(page.name ?? "this artist")")
                LazyVStack(spacing: 10) {
                    ForEach(relatedSongs.indexed) { entry in
                        SongRow(song: entry.song, subtitle: entry.song.artist) {
                            player.play(relatedSongs, from: entry.index, source: artistSource)
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
            .padding(.top, AppSpacing.lg)
        }
    }

    /// RecommendationKit `.relatedArtists` — distinct artists the engine
    /// associates with this one; circles open the artist page.
    @ViewBuilder
    private func similarArtistsSection(_ page: ArtistPage) -> some View {
        if !similarArtists.isEmpty {
            VStack(alignment: .leading, spacing: AppSpacing.sm) {
                SectionTitle(title: "Similar artists", strapline: "Powered by Listenify intelligence")
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(similarArtists) { artist in
                            Button {
                                Haptics.selection()
                                openRoute?(.artist(browseId: artist.browseId))
                            } label: {
                                VStack(spacing: 6) {
                                    Artwork(url: artist.imageURL, size: Art.row, corner: 0, circle: true)
                                        .frame(width: shelfCardWidth, height: shelfCardWidth)
                                    Text(artist.name)
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(AppTheme.primaryText)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.center)
                                }
                                .frame(width: shelfCardWidth)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Open \(artist.name)")
                        }
                    }
                }
                .contentMargins(.horizontal, 16, for: .scrollContent)
            }
            .padding(.top, AppSpacing.lg)
        }
    }

    /// MusicBrainz genre tags as chips — omitted when the provider has none.
    @ViewBuilder
    private func artistGenresSection() -> some View {
        if let genres = metadata?.genres, !genres.isEmpty {
            VStack(alignment: .leading, spacing: AppSpacing.sm) {
                SectionTitle(title: "Genres")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(genres, id: \.self) { genre in
                            Text(genre)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(AppTheme.primaryText)
                                .textCase(.lowercase)
                                .padding(.horizontal, 12)
                                .frame(height: 34)
                                .liquidGlass(in: Capsule())
                        }
                    }
                }
                .contentMargins(.horizontal, 16, for: .scrollContent)
            }
            .padding(.horizontal, 16)
            .padding(.top, AppSpacing.lg)
        }
    }

    /// Real library footprint — downloads and playlist appearances for this
    /// artist. Only renders when the user actually owns content.
    @ViewBuilder
    private func libraryFootprintCard(_ page: ArtistPage) -> some View {
        let downloaded = downloadedArtistSongs
        let playlists = playlistsWithArtist
        if !downloaded.isEmpty || !playlists.isEmpty {
            VStack(alignment: .leading, spacing: AppSpacing.sm) {
                SectionTitle(title: "In your library")
                VStack(spacing: 0) {
                    if !downloaded.isEmpty {
                        footprintRow(
                            icon: "arrow.down.circle.fill",
                            title: "\(downloaded.count) downloaded \(downloaded.count == 1 ? "song" : "songs")",
                            detail: ByteCountFormatter.string(fromByteCount: downloaded.reduce(0) { $0 + $1.bytes }, countStyle: .file)
                        )
                    }
                    if !downloaded.isEmpty && !playlists.isEmpty {
                        Divider().padding(.leading, AppSpacing.md + 32)
                    }
                    if !playlists.isEmpty {
                        footprintRow(
                            icon: "music.note.list",
                            title: "In \(playlists.count) \(playlists.count == 1 ? "playlist" : "playlists")",
                            detail: playlists.prefix(3).map(\.name).joined(separator: ", ")
                        )
                    }
                }
                .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous))
            }
            .padding(.horizontal, 16)
            .padding(.top, AppSpacing.lg)
        }
    }

    private func footprintRow(icon: String, title: String, detail: String) -> some View {
        HStack(spacing: AppSpacing.md) {
            Image(systemName: icon)
                .font(.body)
                .foregroundStyle(AppTheme.textAccent)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(AppTheme.primaryText)
                if !detail.isEmpty {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, AppSpacing.md)
        .frame(minHeight: 52)
    }

    /// Personal listening statistics through the existing Rewind data — only
    /// rendered when this artist actually has recorded plays.
    @ViewBuilder
    private func artistStatsLink(_ page: ArtistPage) -> some View {
        if hasArtistStats, let name = page.name {
            NavigationLink(value: StatisticsDestination.artistInsights(key: StatisticsKeys.artist(name))) {
                HStack(spacing: AppSpacing.md) {
                    Image(systemName: "chart.bar.fill")
                        .font(.body)
                        .foregroundStyle(AppTheme.textAccent)
                        .frame(width: 32)
                    Text("Your listening stats")
                        .font(.body.weight(.medium))
                        .foregroundStyle(AppTheme.primaryText)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(AppTheme.subtle)
                }
                .padding(.horizontal, AppSpacing.md)
                .frame(minHeight: 52)
                .contentShape(Rectangle())
                .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous), interactive: true)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .padding(.top, AppSpacing.lg)
        }
    }

    /// External links verified through MusicBrainz URL relations (streaming,
    /// social, homepage) — omitted entirely when unresolved.
    @ViewBuilder
    private func artistExternalLinks() -> some View {
        if let links = metadata?.externalLinks, !links.isEmpty {
            VStack(alignment: .leading, spacing: AppSpacing.sm) {
                SectionTitle(title: "Links")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(links, id: \.url) { link in
                            Link(destination: URL(string: link.url)!) {
                                Label(link.title, systemImage: link.systemImage)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(AppTheme.primaryText)
                                    .padding(.horizontal, 12)
                                    .frame(height: 36)
                            }
                            .liquidGlass(in: Capsule(), interactive: true)
                        }
                    }
                }
                .contentMargins(.horizontal, 16, for: .scrollContent)
            }
            .padding(.horizontal, 16)
            .padding(.top, AppSpacing.lg)
        }
    }

    /// SWR metadata: cached record first (instant), then provider resolution.
    private func loadMetadata() async {
        guard let name = page?.name else { return }
        if metadata == nil {
            metadata = await ArtistMetadataManager.shared.cached(for: browseId)
        }
        if let resolved = await ArtistMetadataManager.shared.metadata(for: browseId, name: name, thumbnailUrl: page?.thumbnailUrl) {
            metadata = resolved
        }
    }

    /// Rewind has real per-artist stats — the link only renders when they exist.
    private func loadArtistStatsFlag() async {
        guard let name = page?.name else { return }
        let key = StatisticsKeys.artist(name)
        await ListeningStatisticsManager.shared.prepareForDisplay()
        insights = try? await ListeningStatisticsManager.shared.store.artistInsights(key: key)
        hasArtistStats = insights != nil
    }

    /// RecommendationKit-powered content: related tracks seeded by the
    /// artist's top song (excluding the artist's own tracks) and distinct
    /// similar artists from the `.relatedArtists` consumer.
    private func loadRecommendations() async {
        guard let page, let seed = page.songs.first else { return }
        let owned = Set(page.songs.map(\.videoId))
        let manager = UserMusicRecommendationManager.shared
        async let tracks = manager.recommendations(for: .relatedTracks, seed: seed, limit: 12, excluding: owned)
        async let artistSeed = manager.recommendations(for: .relatedArtists, seed: seed, limit: 30, excluding: owned)
        let resolvedTracks = await tracks
        relatedSongs = resolvedTracks.filter { !owned.contains($0.videoId) }.prefix(6).map { $0 }
        var seen = Set<String>()
        similarArtists = await artistSeed.compactMap { song -> SimilarArtistEntry? in
            guard let id = song.artistId, !id.isEmpty, id != browseId, seen.insert(id).inserted else { return nil }
            let credited = song.creditedArtists.first { $0.browseId == id }
            return SimilarArtistEntry(browseId: id, name: credited?.name ?? song.artist, imageURL: song.thumbnailUrl)
        }
    }

    private func openMusicBrainzArtist(_ page: ArtistPage, discography: Bool) {
        Task(priority: .userInitiated) {
            guard let engine = MusicBrainzRuntime.shared.engine,
                  let name = page.name,
                  let resolution = try? await engine.resolver.resolveArtist(name: name, localID: browseId, priority: .userInitiated) else { return }
            openMusicBrainz?(discography
                ? .artistDiscography(artistID: resolution.artist.id, name: resolution.artist.name)
                : .artistInformation(artistID: resolution.artist.id, name: resolution.artist.name))
        }
    }

    private func topSongsSection(_ page: ArtistPage) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            HStack(alignment: .center, spacing: AppSpacing.sm) {
                SectionTitle(title: "Popular")
                if let more = page.moreSongsBrowseId {
                    Button("See All") {
                        Haptics.selection()
                        openRoute?(.artistSongs(name: page.name ?? "Top Songs", browseId: more, artistBrowseId: browseId))
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textAccent)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
            }
            .padding(.horizontal, 16)

            LazyVStack(spacing: 10) {
                ForEach(page.songs.indexed) { entry in
                    let i = entry.index
                    let song = entry.song
                    SongRow(
                        song: song,
                        number: i + 1,
                        subtitle: song.albumName?.isEmpty == false ? song.albumName : song.artist,
                        trailingText: playcountText(for: song),
                        showsArtworkWithNumber: true
                    ) {
                        player.play(page.songs, from: i, source: artistSource)
                    }
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.top, AppSpacing.sm)
    }

    /// Spotify stream count for the Popular row — matched by normalized
    /// title; nothing shown when Spotify doesn't publish the count.
    private func playcountText(for song: Song) -> String? {
        guard FeatureFlags.isEnabled(FeatureFlags.spotifyArtistStats),
              let metadata, let count = metadata.playcount(for: song) else { return nil }
        return ArtistMetadata.formattedPlaycount(count)
    }

    private func artistShelfSection(_ shelf: HomeShelf) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            HStack(alignment: .center, spacing: AppSpacing.sm) {
                SectionTitle(title: shelf.title, strapline: shelf.strapline)
                if let more = shelf.moreBrowseId {
                    Button("See All") {
                        Haptics.selection()
                        openRoute?(.shelf(browseId: more, title: shelf.title))
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textAccent)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
            }
            .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(shelf.items) { item in
                        ShelfCard(item: item, width: shelfCardWidth)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                Haptics.selection()
                                if let id = item.browseId {
                                    openRoute?(.of(browseId: id, title: item.title))
                                } else if let song = item.song {
                                    player.play([song], source: artistSource)
                                }
                            }
                    }
                }
            }
            .contentMargins(.horizontal, 16, for: .scrollContent)
        }
        .padding(.top, AppSpacing.lg)
    }

    private func aboutSection(_ description: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: "About")
            Text(description)
                .font(.footnote)
                .foregroundStyle(AppTheme.subtle)
                .lineSpacing(3)
                .lineLimit(aboutExpanded ? nil : 5)
            if description.count > 260 {
                Button(aboutExpanded ? "Show Less" : "Show More") {
                    Haptics.selection()
                    withAnimation { aboutExpanded.toggle() }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppTheme.textAccent)
                .accessibilityLabel(aboutExpanded ? "Show less of the artist description" : "Show more of the artist description")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, AppSpacing.lg)
    }

    private func artistActionBar(_ page: ArtistPage) -> some View {
        let tint = artworkColors ? AppTheme.adaptiveTint(from: headerTint) : AppTheme.accent
        return HStack(spacing: AppSpacing.lg) {
            // Circular shuffle — starts a shuffled artist session via the
            // existing shuffle presenter.
            Button {
                Haptics.impact(.light)
                ShuffleModePresenter.shared.activate(for: player, songs: page.songs, source: artistSource)
            } label: {
                Image(systemName: "shuffle")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(AppTheme.primaryText)
                    .frame(width: 48, height: 48)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .liquidGlass(in: Circle(), interactive: true)
            .disabled(page.songs.isEmpty)
            .accessibilityLabel("Shuffle Play")

            // Large centered capsule play — accent tinted.
            Button {
                Haptics.impact(.light)
                if isArtistCurrent {
                    player.toggle()
                } else {
                    player.play(page.songs, source: artistSource)
                }
            } label: {
                Label(isArtistPlaying ? "Pause" : "Play", systemImage: isArtistPlaying ? "pause.fill" : "play.fill")
                    .font(.headline)
                    .foregroundStyle(Color.white)
                    .frame(minWidth: 148)
                    .frame(height: 52)
            }
            .buttonStyle(.plain)
            .liquidGlassButton(prominent: true, tint: tint)
            .disabled(page.songs.isEmpty)
            .accessibilityLabel(isArtistPlaying ? "Pause" : "Play")

            // Circular follow — persistent local follow state.
            Button {
                toggleFollow(page: page)
            } label: {
                Image(systemName: isFollowed ? "checkmark" : "plus")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(isFollowed ? AppTheme.accent : AppTheme.primaryText)
                    .frame(width: 48, height: 48)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .liquidGlass(in: Circle(), interactive: true)
            .accessibilityLabel(isFollowed ? "Following — remove from library" : "Follow Artist")
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
        .padding(.top, AppSpacing.xs)
        .padding(.bottom, AppSpacing.md)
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
