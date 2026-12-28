import OpenAuthKit
import OpenTuneCore
import RecommendationKit
import SwiftUI

struct KitQuickPickOutcome {
    var recommendationID: String
    var song: Song
    var objective: RecommendationKit.RecommendationObjective
}

struct HomeView: View {
    @PlayerHandle private var player
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var localSync: LocalSyncManager
    @EnvironmentObject private var authManager: OpenAuthManager
    @ObservedObject private var rediscoverStore = RediscoverStore.shared
    @ObservedObject private var userChoices = UserMusicChoicesCoordinator.shared
    @AppStorage("discovery.personalizationEnabled") private var personalizationEnabled = true
    @Environment(\.openRoute) private var openRoute
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openSocial) private var openSocial
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .subheadline) private var recentCardWidth: CGFloat = 150

    @State private var kitQuickPicks: [FrequentHomeItem] = []
    @State private var kitOutcomes: [String: KitQuickPickOutcome] = [:]
    @State private var kitHomeRecommendations: [Song] = []
    @State private var kitHomeOutcomes: [String: KitQuickPickOutcome] = [:]
    /// Video ids that belong to a recommendation surface. Only these feed the
    /// exposure ledger, so a library favourite is never punished for being shown.
    @State private var recommendationVideoIds: Set<String> = []
    /// Cards already counted in this Home load, so a scroll back does not double count.
    @State private var exposedRecommendationIds: Set<String> = []
    @State private var shelves: [HomeShelf] = []
    @State private var continuation: String?
    @State private var loading = false
    @State private var loadingMore = false
    @State private var loadMoreError = false
    @State private var structuredError: StructuredNetworkError?
    @State private var isOnline = true
    @State private var selectedRecentCollection: RecentAlbumCollection?
    @State private var selectedShelf: ShelfSelection?
    @State private var showingAllRecentlyPlayed = false

    @State private var recentlyPlayedEntries: [RecentlyPlayedEntry] = []
    @State private var feedShelves: [HomeFeedShelf] = []
    @State private var heavyRotationSongs: [Song] = []
    @State private var topTrackItems: [ShelfItem] = []
    @State private var recommendedItems: [ShelfItem] = []

    @State private var predictions: [PredictiveHomeSuggestion] = []
    @State private var frequentItems: [FrequentHomeItem] = []
    @State private var prominentSuggestionId: String?
    @State private var lastPredictionRefresh: Date?
    @State private var predictionGeneration = 0
    @State private var selectedMixDetail: TrackCollectionSelection?
    @State private var selectedRediscoverKind: RediscoverCollectionKind?

    private var shownPredictiveVideoIds: Set<String> {
        var ids = Set<String>()
        for suggestion in predictions where suggestion.kind == .song {
            if let videoId = suggestion.videoId { ids.insert(videoId) }
        }
        for item in frequentItems where item.kind == .song {
            if let videoId = item.videoId { ids.insert(videoId) }
        }
        return ids
    }

    private var prominentArtworkURL: String? {
        let id = prominentSuggestionId ?? predictions.first?.id
        return predictions.first { $0.id == id }?.thumbnailUrl ?? predictions.first?.thumbnailUrl
    }

    private var homeRecommendations: [Song] {
        let kitSongs = kitHomeRecommendations.filter { !shownPredictiveVideoIds.contains($0.videoId) }
        if !kitSongs.isEmpty { return kitSongs }
        return library.recommendedSongs.filter { !shownPredictiveVideoIds.contains($0.videoId) }
    }

    private func recomputeLocalShelves() {
        recentlyPlayedEntries = RecentlyPlayedEntry.group(library.recent)
        heavyRotationSongs = Self.topTracks(from: library.history)
            .filter { !shownPredictiveVideoIds.contains($0.videoId) }
        topTrackItems = items(for: heavyRotationSongs)
        recommendedItems = items(for: homeRecommendations)
        recommendationVideoIds = Set(homeRecommendations.map(\.videoId))
        rebuildFeedShelves()
    }

    private func rebuildFeedShelves() {
        guard personalizationEnabled else {
            if !feedShelves.isEmpty { feedShelves = [] }
            return
        }
        let inputs = HomeFeedInputs(
            liked: library.liked,
            recent: library.recent,
            history: library.history,
            playlists: library.playlists,
            downloads: library.downloads,
            savedArtists: library.savedArtists,
            recommendations: homeRecommendations,
            remoteShelves: shelves,
            excludedVideoIds: shownPredictiveVideoIds
        )
        let next = HomeFeedSectionResolver.shelves(from: inputs, limit: feedSectionLimit)
        if next != feedShelves {
            feedShelves = next
            #if DEBUG
            let summary = next.map { "\($0.title)[\($0.items.count)]" }.joined(separator: " | ")
            NSLog("[OpenTuneFeed] %d sections: %@", next.count, summary)
            #endif
        }
    }

    private let feedSectionLimit = 24

    private static func topTracks(from history: [PlayRecord]) -> [Song] {
        let cutoff = Date().addingTimeInterval(-14 * 86_400)
        var counts: [String: Int] = [:]
        var latestSong: [String: Song] = [:]
        for record in history where record.playedAt >= cutoff {
            counts[record.song.videoId, default: 0] += 1
            if latestSong[record.song.videoId] == nil {
                latestSong[record.song.videoId] = record.song
            }
        }
        return counts
            .filter { $0.value >= 2 }
            .sorted { $0.value > $1.value }
            .prefix(20)
            .compactMap { latestSong[$0.key] }
    }

    /// One StyleKit home section. Order + visibility come from
    /// `SKLayoutEngine.orderedHomeSections` (Layouts in Core Customization).
    @ViewBuilder
    private func homeSection(_ section: SKHomeSection) -> some View {
        switch section {
        case .quickPicks:
            if !predictions.isEmpty {
                PredictiveCarouselSection(
                    suggestions: predictions,
                    prominentId: $prominentSuggestionId,
                    actions: cardActions,
                    onSelect: openCard
                )
            }
            if !frequentItems.isEmpty {
                FrequentAccessGrid(items: frequentItems, actions: cardActions, onSelect: openCard)
            }
        case .recentlyPlayed:
            if !recentlyPlayedEntries.isEmpty {
                recentlyPlayedShelf
            }
        case .topTracks:
            if !heavyRotationSongs.isEmpty {
                ShelfItemSection(title: "Top Tracks", items: topTrackItems, seeAll: {
                    selectedShelf = ShelfSelection(title: "Top Tracks", items: topTrackItems, songs: heavyRotationSongs)
                }) { item in
                    open(item, in: topTrackItems, songs: heavyRotationSongs, sourceTitle: String(localized: "Top Tracks"))
                }
            }
        case .recommended:
            if !recommendedItems.isEmpty {
                ShelfItemSection(
                    title: "Recommended For You",
                    items: recommendedItems,
                    seeAll: {
                        selectedShelf = ShelfSelection(title: "Recommended For You", items: recommendedItems, songs: homeRecommendations)
                    },
                    onAppear: { item in
                        if let song = homeRecommendations.first(where: { $0.videoId == item.videoId }) {
                            noteRecommendationShown(song)
                        }
                    }
                ) { item in
                    open(item, in: recommendedItems, songs: homeRecommendations, sourceTitle: String(localized: "Recommended For You"))
                }
            }
            if personalizationEnabled {
                ForEach(feedShelves) { shelf in
                    ShelfItemSection(
                        title: shelf.title,
                        strapline: shelf.strapline,
                        items: shelf.items,
                        seeAll: {
                            selectedShelf = ShelfSelection(
                                title: shelf.title,
                                items: shelf.items,
                                songs: shelf.items.compactMap(\.song)
                            )
                        },
                        onAppear: { item in
                            if let song = item.song { noteRecommendationShown(song) }
                        }
                    ) { item in
                        openFeed(item, in: shelf)
                    }
                }
            }
        case .shelves:
            ForEach(shelves) { s in
                ShelfItemSection(title: s.title, strapline: s.strapline, items: s.items, seeAll: {
                    selectedShelf = ShelfSelection(title: s.title, items: s.items, songs: nil)
                }) { item in
                    open(item, in: s.items, songs: nil, sourceTitle: s.title)
                }
            }
        case .mixes:
            if personalizationEnabled {
                ForEach(userChoices.sections) { section in
                    UserMusicChoicesShelfView(
                        section: section,
                        onSeeAllCollection: { selectedMixDetail = $0 },
                        onSeeAllBrowse: { title, items in
                            selectedShelf = ShelfSelection(title: title, items: items, songs: nil)
                        }
                    )
                }
            }
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: AppSpacing.lg) {
                if !isOnline {
                    offlineBanner
                }

                if let presence = localSync.primaryRemotePresence {
                    NavigationLink(value: SettingsDestination.deviceSync) {
                        remotePresencePill(presence)
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal)
                }

                if FeatureFlags.isEnabled(FeatureFlags.songToNote) {
                    STNCompactCard()
                        .padding(.horizontal)
                }

                AdKitPlacementSlot(placement: .home, adType: .native)

                AdKitPlacementSlot(placement: .home, adType: .banner)

                ForEach(ProductionStyleValues.orderedHomeSections) { section in
                    homeSection(section)
                }

                AdKitPlacementSlot(placement: .recommendations, adType: .sponsoredRecommendation)

                if loading && shelves.isEmpty {
                    ProgressView("Loading your music…")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, AppSpacing.lg)
                } else if !isOnline && shelves.isEmpty && userChoices.sections.isEmpty {
                    ContentUnavailableView {
                        Label("You're offline", systemImage: "wifi.slash")
                    } description: {
                        Text("Connect to the internet to browse YouTube Music shelves, or play your downloads from Library.")
                    } actions: {
                        Button("Try again") { Task { await load() } }
                    }
                } else if let structuredError, shelves.isEmpty && userChoices.sections.isEmpty {
                    ContentUnavailableView {
                        Label("Couldn't load", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(structuredError.userMessage)
                    } actions: {
                        Button("Try again") { Task { await load() } }
                    }
                } else if !loading && shelves.isEmpty && library.recent.isEmpty && heavyRotationSongs.isEmpty && predictions.isEmpty && frequentItems.isEmpty && userChoices.sections.isEmpty {
                    ContentUnavailableView {
                        Label("Nothing here yet", systemImage: "music.note.house")
                    } description: {
                        Text("Pull to refresh or search for something to listen to.")
                    } actions: {
                        Button("Refresh") { Task { await load() } }
                    }
                } else if continuation != nil || loadingMore {
                    if loadMoreError {
                        Button("Couldn't load more — Try again") {
                            loadMoreError = false
                            Task { await loadMore() }
                        }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(AppTheme.textAccent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, AppSpacing.md)
                    } else {
                        ProgressView("Loading more…")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, AppSpacing.sm)
                            .onAppear { Task { await loadMore() } }
                    }
                }

                if personalizationEnabled {
                    UserMusicChoicesLoadMoreFooter(
                        isLoading: userChoices.isLoadingMore,
                        hasMore: userChoices.hasMore
                    ) {
                        Task { await userChoices.loadMore(library: library) }
                    }
                }
            }
            .padding(.vertical)
            .sheet(item: $selectedShelf) { selection in
                ShelfFullListView(title: selection.title, items: selection.items) { item in
                    open(item, in: selection.items, songs: selection.songs, sourceTitle: selection.title)
                }
            }
        }
        .bottomScrollClearance()
        .sheet(isPresented: $showingAllRecentlyPlayed) {
            RecentlyPlayedListView(entries: recentlyPlayedEntries, selectedRecentCollection: $selectedRecentCollection)
        }
        .sheet(item: $selectedMixDetail) { selection in
            TrackCollectionSheet(selection: selection)
        }
        .sheet(item: $selectedRediscoverKind) { kind in
            RediscoverSheet(kind: kind)
        }
        .artworkBackdrop(prominentArtworkURL)
        .whatsNew(.videoSing)
        .navigationTitle("Home")
        .toolbar {
            if FeatureFlags.isEnabled(FeatureFlags.socialFeatures), authManager.isAuthenticated {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Haptics.selection()
                        openSocial?(.hub)
                    } label: {
                        Image(internalSymbol: .social)
                            .symbolRenderingMode(.monochrome)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(AppTheme.primaryText)
                    }
                    .accessibilityLabel("Social")
                }

                if #available(iOS 26.0, *) {
                    ToolbarSpacer(.fixed, placement: .navigationBarTrailing)
                }
            }

            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    openSettings?()
                } label: {
                    Image(systemName: "gearshape")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(AppTheme.primaryText)
                }
                .accessibilityLabel("Settings")
            }
        }
        .refreshable {
            await UserMusicRecommendationManager.shared.refreshHomeBatch()
            await load(forceRefresh: true)
            await refreshPredictions(force: true)
            await userChoices.refresh(library: library, force: true)
        }
        .sheet(item: $selectedRecentCollection) { collection in
            RecentCollectionSheet(collection: collection)
        }
        .task {
            recomputeLocalShelves()
            userChoices.activate(library: library)
            if let cachedPredictions = await PredictiveHomeCache.load() {
                predictions = cachedPredictions.suggestions
                await loadKitQuickPicks()
                frequentItems = kitQuickPicks + cachedPredictions.frequent
                prominentSuggestionId = cachedPredictions.suggestions.first?.id
                lastPredictionRefresh = cachedPredictions.generatedAt
                recomputeLocalShelves()
            }
            if shelves.isEmpty, let cached = await MusicRepository.cachedHome(allowStale: true) {
                shelves = cached.shelves
                continuation = cached.continuation
                if !cached.isFresh {
                    Task { await load(forceRefresh: true) }
                }
            } else if shelves.isEmpty {
                await load(forceRefresh: false)
            }
            await library.refreshPersonalizedDiscovery()
            await refreshPredictions()
            await userChoices.refresh(library: library)
        }
        .onChange(of: library.revision) { _, _ in
            Task { await userChoices.refresh(library: library) }
        }
        .onChange(of: library.historyCount) {
            recomputeLocalShelves()
            Task { await refreshPredictions() }
        }
        .onChange(of: library.recent) { recomputeLocalShelves() }
        .onChange(of: shelves) { rebuildFeedShelves() }
        .onChange(of: personalizationEnabled) { rebuildFeedShelves() }
        .onChange(of: library.recommendedSongs) {
            recomputeLocalShelves()
            Task { await refreshPredictions() }
        }
        .onChange(of: library.intelligentMixes) { Task { await refreshPredictions() } }
        .onChange(of: rediscoverStore.collections) { Task { await refreshPredictions() } }
        .task {
            for await status in await NetworkMonitor.shared.updates() {
                let wasOffline = !isOnline
                isOnline = status.isConnected
                if wasOffline && status.isConnected && shelves.isEmpty {
                    await load()
                }
            }
        }
    }

    private var offlineBanner: some View {
        HStack(spacing: AppSpacing.sm) {
            Image(systemName: "wifi.slash")
                .foregroundStyle(AppTheme.textAccent)
                .accessibilityHidden(true)
            Text("Offline mode — showing your recent & downloaded music")
                .font(.footnote.weight(.medium))
                .foregroundStyle(AppTheme.subtle)
            Spacer()
        }
        .padding(.horizontal, AppSpacing.md)
        .padding(.vertical, AppSpacing.sm)
        .background(AppTheme.card, in: RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous))
        .padding(.horizontal)
    }

    private func remotePresencePill(_ presence: RemotePlaybackPresence) -> some View {
        HStack(spacing: AppSpacing.sm) {
            Image(systemName: presence.platform == .macOS ? "laptopcomputer" : "iphone")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(AppTheme.textAccent)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text("\(presence.isPlaying ? "Playing" : "Paused") on \(presence.deviceName)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.primaryText)
                    .lineLimit(1)

                if let title = presence.title, !title.isEmpty {
                    Text(presence.artist?.isEmpty == false ? "\(title) · \(presence.artist ?? "")" : title)
                        .font(.caption2)
                        .foregroundStyle(AppTheme.subtle)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 0)

            Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(AppTheme.subtle)
        }
        .padding(.horizontal, AppSpacing.md)
        .padding(.vertical, AppSpacing.sm)
        .background(AppTheme.card, in: Capsule())
    }

    private func items(for songs: [Song]) -> [ShelfItem] {
        songs.map {
            ShelfItem(
                title: $0.title,
                subtitle: $0.artist,
                thumbnailUrl: $0.thumbnailUrl,
                videoId: $0.videoId,
                browseId: nil,
                explicit: $0.isExplicit == true
            )
        }
    }

    private func openFeed(_ item: ShelfItem, in shelf: HomeFeedShelf) {
        if let browseId = item.browseId, browseId.hasPrefix(playlistTilePrefix) {
            openRoute?(.playlist(id: String(browseId.dropFirst(playlistTilePrefix.count))))
            return
        }
        let songs = shelf.items.compactMap(\.song)
        open(item, in: shelf.items, songs: songs.isEmpty ? nil : songs, sourceTitle: shelf.title)
    }

    private func homeSource(for target: HomeCardTarget) -> PlaybackSource {
        .named(target.kind == .song ? String(localized: "Home") : target.title, icon: "house.fill")
    }

    private func open(_ item: ShelfItem, in items: [ShelfItem], songs: [Song]?, sourceTitle: String? = nil) {
        if let browseId = item.browseId {
            openRoute?(.of(browseId: browseId, title: item.title))
        } else if let songs, let i = songs.firstIndex(where: { $0.videoId == item.videoId }) {
            recordKitHomeSelection(songs[i])
            player.play(songs, from: i, source: .named(sourceTitle ?? String(localized: "Home"), icon: "house.fill"))
        } else if let song = item.song {
            player.play([song], source: .named(sourceTitle ?? String(localized: "Home"), icon: "house.fill"))
        }
    }

    private func load(forceRefresh: Bool = false) async {
        guard !loading else { return }
        loading = true
        defer { loading = false }

        let online = await NetworkMonitor.shared.isOnline
        isOnline = online
        guard online else {
            if shelves.isEmpty, let cached = await MusicRepository.cachedHome(allowStale: true) {
                shelves = cached.shelves
                continuation = cached.continuation
                structuredError = nil
            } else if shelves.isEmpty {
                structuredError = .offline
            }
            return
        }

        do {
            let page = try await MusicRepository.home(forceRefresh: forceRefresh)
            if shelves != page.shelves { shelves = page.shelves }
            continuation = page.continuation
            structuredError = nil
        } catch {
            if shelves.isEmpty {
                structuredError = StructuredNetworkError.from(error)
            }
        }
    }

    private func loadMore() async {
        guard let token = continuation, !loading, !loadingMore else { return }
        loadingMore = true
        defer { loadingMore = false }

        do {
            let page = try await MusicRepository.moreHome(token)
            shelves += page.shelves.filter { s in !shelves.contains { $0.title == s.title } }
            continuation = page.continuation
            loadMoreError = false
        } catch {
            loadMoreError = true
        }
    }

    private func refreshPredictions(force: Bool = false) async {
        let now = Date()
        if !force, let last = lastPredictionRefresh,
           now.timeIntervalSince(last) < PredictiveHomeEngine.refreshInterval, !predictions.isEmpty {
            return
        }
        predictionGeneration &+= 1
        let generation = predictionGeneration
        let inputs = PredictiveHomeInputs(
            now: now,
            snapshot: MusicMemoryManager.shared.snapshot,
            recent: library.recent,
            history: library.history,
            liked: library.liked,
            allLibrarySongs: library.allLibrarySongs,
            playlists: library.playlists,
            saved: library.saved,
            savedArtists: library.savedArtists,
            intelligentMixes: library.intelligentMixes,
            rediscoverCollections: rediscoverStore.collections,
            djActive: DJSession.shared.isActive,
            djCurrent: DJSession.shared.current,
            djUpcoming: DJSession.shared.upcoming,
            addedDates: library.addedDates,
            playCounts: library.playCounts,
            lastPlayedDates: library.lastPlayedDates
        )
        let payload = await Task.detached(priority: .userInitiated) {
            PredictiveHomeEngine.rank(inputs)
        }.value
        guard !Task.isCancelled, generation == predictionGeneration else { return }
        await PredictiveHomeCache.save(payload)
        lastPredictionRefresh = now
        await loadKitQuickPicks()
        let apply = {
            self.predictions = payload.suggestions
            self.frequentItems = self.kitQuickPicks + payload.frequent
            if let prominent = self.prominentSuggestionId,
               !payload.suggestions.contains(where: { $0.id == prominent }) {
                self.prominentSuggestionId = payload.suggestions.first?.id
            } else if self.prominentSuggestionId == nil {
                self.prominentSuggestionId = payload.suggestions.first?.id
            }
            self.recomputeLocalShelves()
        }
        if reduceMotion {
            apply()
        } else {
            withAnimation(.easeInOut(duration: 0.35), apply)
        }
    }

    private var cardActions: HomeCardActions {
        HomeCardActions(
            play: playCard,
            shuffle: shuffleCard,
            playNext: playNextCard,
            addToLibrary: addToLibraryCard,
            download: downloadCard,
            canAddToLibrary: canAddToLibraryCard,
            isInLibrary: isInLibraryCard
        )
    }

    private func loadKitQuickPicks() async {
        guard UserMusicRecommendationManager.shared.isEnabled else {
            kitQuickPicks = []
            kitOutcomes = [:]
            kitHomeRecommendations = []
            kitHomeOutcomes = [:]
            recomputeLocalShelves()
            return
        }
        let homeResults = await UserMusicRecommendationManager.shared.recommendationResults(for: .home, limit: 30)
        // The per-listener models re-rank the shelf, so Home uses the same taste
        // and context signals as the player and the DJ.
        kitHomeRecommendations = await MusicIntelligenceRuntime.shared.rerank(
            homeResults.map(\.song), objective: .forYou, limit: 30
        )
        // A new Home load is a new exposure opportunity for every card.
        exposedRecommendationIds.removeAll()
        var homeOutcomes: [String: KitQuickPickOutcome] = [:]
        for entry in homeResults {
            homeOutcomes[entry.song.videoId] = KitQuickPickOutcome(
                recommendationID: entry.result.recommendationID,
                song: entry.song,
                objective: entry.objective
            )
        }
        kitHomeOutcomes = homeOutcomes
        let results = await UserMusicRecommendationManager.shared.recommendationResults(
            for: .quickPicks,
            limit: 8
        )
        var cards: [FrequentHomeItem] = []
        var outcomes: [String: KitQuickPickOutcome] = [:]
        var seenAlbums = Set<String>()
        var seenArtists = Set<String>()
        for entry in results {
            let song = entry.song
            let albumKey = (song.albumId.flatMap { $0.isEmpty ? nil : $0 })
                ?? (song.albumName.flatMap { $0.isEmpty ? nil : $0 })
            guard let albumKey else { continue }
            let artistKey = MusicMemorySnapshot.artistKey(for: song)
            guard artistKey.isEmpty || seenArtists.insert(artistKey).inserted else { continue }
            guard seenAlbums.insert(albumKey).inserted else { continue }
            let songs = results.map(\.song).filter { candidate in
                ((candidate.albumId.flatMap { $0.isEmpty ? nil : $0 })
                    ?? (candidate.albumName.flatMap { $0.isEmpty ? nil : $0 })) == albumKey
            }
            let id = "kit:album:\(albumKey)"
            cards.append(FrequentHomeItem(
                id: id,
                kind: .album,
                title: (song.albumName.flatMap { $0.isEmpty ? nil : $0 }) ?? song.title,
                subtitle: song.artist,
                thumbnailUrl: song.thumbnailUrl,
                browseId: song.albumId,
                songs: songs,
                score: entry.result.score
            ))
            outcomes[id] = KitQuickPickOutcome(
                recommendationID: entry.result.recommendationID,
                song: song,
                objective: entry.objective
            )
        }
        kitQuickPicks = cards
        kitOutcomes = outcomes
        recomputeLocalShelves()
    }

    private func openCard(_ target: HomeCardTarget) {
        if let picked = kitOutcomes[target.id] {
            Task {
                await UserMusicRecommendationManager.shared.recordOutcome(
                    recommendationID: picked.recommendationID,
                    item: picked.song,
                    objective: picked.objective,
                    outcome: .selected
                )
            }
        } else if let song = target.songs.first {
            recordKitHomeSelection(song)
        }
        switch target.kind {
        case .song:
            if let song = target.songs.first { player.play([song], source: homeSource(for: target)) }
        case .album:
            if let browseId = target.browseId {
                openRoute?(.collection(browseId: browseId, title: target.title))
            } else if !target.songs.isEmpty {
                selectedMixDetail = TrackCollectionSelection(title: target.title, subtitle: target.subtitle, songs: target.songs)
            }
        case .artist:
            if let browseId = target.browseId { openRoute?(.artist(browseId: browseId)) }
        case .playlist:
            if let id = target.playlistId { openRoute?(.playlist(id: id)) }
        case .mix:
            selectedMixDetail = TrackCollectionSelection(title: target.title, subtitle: target.subtitle, songs: target.songs)
        case .rediscover:
            if let kind = target.rediscoverKind { selectedRediscoverKind = kind }
        case .dj:
            if !target.songs.isEmpty {
                player.play(target.songs, source: homeSource(for: target))
            }
        }
    }

    private func playCard(_ target: HomeCardTarget) {
        switch target.kind {
        default:
            if let song = target.songs.first, target.kind == .song {
                recordKitHomeSelection(song)
                player.play([song], source: homeSource(for: target))
            } else if !target.songs.isEmpty {
                player.play(target.songs, source: homeSource(for: target))
            }
        }
    }

    /// Only recommendation surfaces feed the exposure ledger.
    private func noteRecommendationShown(_ song: Song) {
        guard recommendationVideoIds.contains(song.videoId) else { return }
        guard exposedRecommendationIds.insert(song.videoId).inserted else { return }
        MusicIntelligenceRuntime.shared.noteRecommendationShown(song)
    }

    private func noteRecommendationSelected(_ song: Song) {
        guard recommendationVideoIds.contains(song.videoId) else { return }
        MusicIntelligenceRuntime.shared.noteRecommendationSelected(song)
    }

    private func recordKitHomeSelection(_ song: Song) {
        noteRecommendationSelected(song)
        guard let picked = kitHomeOutcomes[song.videoId] else { return }
        Task {
            await UserMusicRecommendationManager.shared.recordOutcome(
                recommendationID: picked.recommendationID,
                item: picked.song,
                objective: picked.objective,
                outcome: .selected
            )
        }
    }

    private func shuffleCard(_ target: HomeCardTarget) {
        guard !target.songs.isEmpty else { return }
        ShuffleModePresenter.shared.activate(for: player, songs: target.songs, source: homeSource(for: target))
    }

    private func playNextCard(_ target: HomeCardTarget) {
        guard !target.songs.isEmpty else { return }
        guard player.current != nil else { return player.play(target.songs, source: homeSource(for: target)) }
        for song in target.songs.reversed() { player.playNext(song) }
    }

    private func addToLibraryCard(_ target: HomeCardTarget) {
        switch target.kind {
        case .song:
            if let song = target.songs.first { library.toggleSavedSong(song) }
        case .album, .playlist:
            if let browseId = target.browseId {
                library.toggleSaved(SavedCollection(
                    browseId: browseId, title: target.title, subtitle: target.subtitle, thumbnailUrl: target.thumbnailUrl
                ))
            }
        case .artist:
            if let browseId = target.browseId {
                library.toggleSavedArtist(SavedArtist(browseId: browseId, name: target.title, thumbnailUrl: target.thumbnailUrl))
            }
        default:
            break
        }
    }

    private func canAddToLibraryCard(_ target: HomeCardTarget) -> Bool {
        switch target.kind {
        case .song:
            return target.songs.first != nil
        case .album, .playlist:
            return target.browseId != nil
        case .artist:
            return target.browseId != nil
        default:
            return false
        }
    }

    private func isInLibraryCard(_ target: HomeCardTarget) -> Bool {
        switch target.kind {
        case .song:
            return target.songs.first.map { library.isSavedSong($0) } ?? false
        case .album, .playlist:
            return target.browseId.map { library.isSaved($0) } ?? false
        case .artist:
            return target.browseId.map { library.isSavedArtist($0) } ?? false
        default:
            return false
        }
    }

    private func downloadCard(_ target: HomeCardTarget) {
        if target.kind == .song, let song = target.songs.first {
            library.download(song)
        } else if !target.songs.isEmpty {
            library.downloadAll(target.songs)
        }
    }

    private var recentlyPlayedShelf: some View {
        ShelfSection(title: "Recently Played", seeAll: { showingAllRecentlyPlayed = true }) {
            ForEach(recentlyPlayedEntries) { entry in
                switch entry {
                case .song(let song):
                    Button {
                        Haptics.selection()
                        if let i = library.recent.firstIndex(where: { $0.videoId == song.videoId }) {
                            player.play(library.recent, from: i, source: .named(String(localized: "Recently Played"), icon: "clock"))
                        } else {
                            player.play([song], source: .named(String(localized: "Recently Played"), icon: "clock"))
                        }
                    } label: {
                        ShelfCard(
                            item: ShelfItem(
                                title: song.title,
                                subtitle: song.artist,
                                thumbnailUrl: song.thumbnailUrl,
                                videoId: song.videoId,
                                browseId: nil,
                                explicit: song.isExplicit == true
                            )
                        )
                    }
                    .buttonStyle(.plain)
                    .songContextMenu(song)

                case .album(let collection):
                    Button {
                        Haptics.selection()
                        if let albumId = collection.albumId {
                            openRoute?(.collection(browseId: albumId, title: collection.title))
                        } else {
                            selectedRecentCollection = collection
                        }
                    } label: {
                        RecentCollectionCard(collection: collection, width: recentCardWidth)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button {
                            player.play(collection.songs, from: 0, source: .named(collection.title, icon: "square.stack"))
                        } label: {
                            Label("Play Recent Tracks", systemImage: "play.fill")
                        }
                        Button {
                            ShuffleModePresenter.shared.activate(for: player, songs: collection.songs, source: .named(collection.title, icon: "square.stack"))
                        } label: {
                            Label("Shuffle Recent Tracks", systemImage: "shuffle")
                        }
                    }
                }
            }
        }
    }
}

enum RecentlyPlayedEntry: Identifiable, Sendable {
    case song(Song)
    case album(RecentAlbumCollection)

    var id: String {
        switch self {
        case .song(let song):
            return "song:\(song.videoId)"
        case .album(let album):
            return "album:\(album.id)"
        }
    }

    static func albumKey(for song: Song) -> String? {
        if let albumId = song.albumId?.trimmingCharacters(in: .whitespacesAndNewlines), !albumId.isEmpty {
            return "id:\(albumId)"
        }
        if let albumName = song.albumName?.trimmingCharacters(in: .whitespacesAndNewlines), !albumName.isEmpty {
            let artistKey = song.artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return "name:\(albumName.lowercased())|\(artistKey)"
        }
        return nil
    }

    static func group(_ songs: [Song]) -> [RecentlyPlayedEntry] {
        var groupedSongs: [String: [Song]] = [:]
        var orderedTokens: [(key: String?, song: Song)] = []
        orderedTokens.reserveCapacity(songs.count)

        for song in songs {
            if let key = albumKey(for: song) {
                groupedSongs[key, default: []].append(song)
                orderedTokens.append((key, song))
            } else {
                orderedTokens.append((nil, song))
            }
        }

        var emittedAlbumKeys = Set<String>()
        var entries: [RecentlyPlayedEntry] = []
        entries.reserveCapacity(songs.count)

        for (key, song) in orderedTokens {
            if let key, let albumSongs = groupedSongs[key], albumSongs.count >= 2 {
                guard emittedAlbumKeys.insert(key).inserted else { continue }
                let albumId = albumSongs.compactMap(\.albumId).first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                let albumTitle = albumSongs.compactMap(\.albumName).first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? song.title
                let thumbnailUrl = albumSongs.compactMap(\.thumbnailUrl).first { !$0.isEmpty }
                entries.append(
                    .album(
                        RecentAlbumCollection(
                            id: key,
                            albumId: albumId,
                            title: albumTitle,
                            artist: song.artist,
                            thumbnailUrl: thumbnailUrl,
                            songs: albumSongs
                        )
                    )
                )
            } else {
                entries.append(.song(song))
            }
        }

        return entries
    }
}

struct RecentAlbumCollection: Identifiable, Sendable {
    let id: String
    let albumId: String?
    let title: String
    let artist: String
    let thumbnailUrl: String?
    let songs: [Song]

    var explicit: Bool {
        songs.contains { $0.isExplicit == true }
    }
}

struct RecentCollectionCard: View {
    let collection: RecentAlbumCollection
    var width: CGFloat? = 150

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomTrailing) {
                Group {
                    if let width {
                        Artwork(url: collection.thumbnailUrl, size: Art.card, corner: 10)
                            .frame(width: width, height: width)
                    } else {
                        Artwork(url: collection.thumbnailUrl, size: Art.card, corner: 10)
                            .aspectRatio(1, contentMode: .fit)
                    }
                }

                HStack(spacing: 4) {
                    Image(systemName: "square.stack.fill")
                        .font(.caption2.weight(.semibold))
                    Text("\(collection.songs.count)")
                        .font(.caption2.weight(.bold).monospacedDigit())
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(.black.opacity(0.65), in: Capsule())
                .padding(8)
            }

            Text(collection.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppTheme.primaryText)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: width ?? .infinity, alignment: .leading)

            SubtitleLine(
                text: "\(collection.artist) · \(songCount(collection.songs.count))",
                explicit: collection.explicit,
                font: .caption
            )
            .frame(maxWidth: width ?? .infinity, alignment: .leading)
        }
        .frame(width: width)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(collection.title), album by \(collection.artist), \(songCount(collection.songs.count)) recently played")
    }
}

private struct ShelfSelection: Identifiable {
    let id = UUID()
    let title: String
    let items: [ShelfItem]
    let songs: [Song]?
}

private struct RecentlyPlayedListView: View {
    @PlayerHandle private var player
    @EnvironmentObject private var library: Library
    @Environment(\.openRoute) private var openRoute
    @Environment(\.dismiss) private var dismiss

    let entries: [RecentlyPlayedEntry]
    @Binding var selectedRecentCollection: RecentAlbumCollection?

    var body: some View {
        NavigationStack {
            List(entries) { entry in
                switch entry {
                case .song(let song):
                    SongRow(song: song) {
                        if let i = library.recent.firstIndex(where: { $0.videoId == song.videoId }) {
                            player.play(library.recent, from: i, source: .named(String(localized: "Recently Played"), icon: "clock"))
                        } else {
                            player.play([song], source: .named(String(localized: "Recently Played"), icon: "clock"))
                        }
                        dismiss()
                    }
                    .listRowBackground(Color.clear)
                case .album(let collection):
                    Button {
                        if let albumId = collection.albumId {
                            openRoute?(.collection(browseId: albumId, title: collection.title))
                        } else {
                            selectedRecentCollection = collection
                        }
                        dismiss()
                    } label: {
                        HStack(spacing: AppSpacing.sm) {
                            Artwork(url: collection.thumbnailUrl)
                                .frame(width: 44, height: 44)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(collection.title)
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(AppTheme.primaryText)
                                    .lineLimit(2)
                                Text("\(collection.artist) · \(songCount(collection.songs.count))")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.subtle)
                                    .lineLimit(2)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.forward")
                                .foregroundStyle(AppTheme.subtle)
                        }
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(AppTheme.background)
            .navigationTitle("Recently Played")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

struct RecentCollectionSheet: View {
    @PlayerHandle private var player
    @Environment(\.dismiss) private var dismiss

    let collection: RecentAlbumCollection

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: AppSpacing.md) {
                        Artwork(url: collection.thumbnailUrl, size: Art.card, corner: 12)
                            .frame(width: 72, height: 72)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(collection.title)
                                .font(.headline)
                                .foregroundStyle(AppTheme.primaryText)
                                .lineLimit(2)
                            Text(collection.artist)
                                .font(.subheadline)
                                .foregroundStyle(AppTheme.subtle)
                                .lineLimit(1)
                            Text("\(songCount(collection.songs.count)) recently played")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textAccent)
                        }
                    }
                    .padding(.vertical, AppSpacing.xs)
                    .listRowBackground(Color.clear)

                    HStack(spacing: AppSpacing.sm) {
                        Button {
                            Haptics.selection()
                            player.play(collection.songs, from: 0, source: .named(collection.title, icon: "square.stack"))
                            dismiss()
                        } label: {
                            Label("Play", systemImage: "play.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .liquidGlassButton(prominent: true)

                        Button {
                            Haptics.selection()
                            ShuffleModePresenter.shared.activate(for: player, songs: collection.songs, source: .named(collection.title, icon: "square.stack"))
                            dismiss()
                        } label: {
                            Label("Shuffle", systemImage: "shuffle")
                                .frame(maxWidth: .infinity)
                        }
                        .liquidGlassButton(prominent: false)
                    }
                    .listRowBackground(Color.clear)
                }

                Section("Played Tracks") {
                    ForEach(collection.songs.indexed) { entry in
                        let index = entry.index
                        let song = entry.song
                        SongRow(song: song) {
                            player.play(collection.songs, from: index, source: .named(collection.title, icon: "square.stack"))
                            dismiss()
                        }
                        .listRowBackground(Color.clear)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(AppTheme.background)
            .navigationTitle(collection.title.isEmpty ? "Recently Played" : collection.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
