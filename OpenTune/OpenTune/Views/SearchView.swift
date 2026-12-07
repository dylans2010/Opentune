import OpenTuneCore
import SwiftUI
import UIKit

enum SearchScope: String, CaseIterable, Identifiable {
    case all = "All"
    case songs = "Songs"
    case albums = "Albums"
    case artists = "Artists"
    case playlists = "Playlists"
    case inLibrary = "In Library"

    var id: String { rawValue }

    var innertubeParams: String? {
        switch self {
        case .songs: return MusicCatalogSearch.songsParams
        case .albums: return "EgWKAQIYAWoMEA4QChADEAQQCRAF"
        case .artists: return "EgWKAQIgAWoMEA4QChADEAQQCRAF"
        case .playlists: return "EgeKAQQoAEABagwQDhAKEAMQBBAJEAU="
        case .all, .inLibrary: return nil
        }
    }
}

@MainActor
enum PendingSearchQuery {
    private static var value: String?

    static func set(_ query: String?) {
        let trimmed = query?.trimmingCharacters(in: .whitespacesAndNewlines)
        value = trimmed?.isEmpty == false ? trimmed : nil
    }

    static func take() -> String? {
        defer { value = nil }
        return value
    }
}

struct RecentSearchItem: Codable, Hashable, Identifiable, Sendable {
    enum Kind: String, Codable, Hashable, Sendable {
        case song
        case artist
        case album
        case playlist
    }

    let kind: Kind
    let id: String
    let title: String
    let subtitle: String
    let artworkURL: String?
    let videoId: String?
    let browseId: String?
    let durationText: String?
    let artistId: String?
    let albumId: String?
    let albumName: String?
    let isVideo: Bool?
    let isExplicit: Bool?

    var typeLabel: String {
        switch kind {
        case .artist:
            return "Artist"
        case .song:
            return subtitle.isEmpty ? "Song" : "Song • \(subtitle)"
        case .album:
            return formattedBrowseSubtitle(prefix: "Album")
        case .playlist:
            return formattedBrowseSubtitle(prefix: "Playlist")
        }
    }

    private func formattedBrowseSubtitle(prefix: String) -> String {
        let trimmed = subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return prefix }
        if trimmed.localizedCaseInsensitiveContains(prefix) {
            return trimmed
        }
        return "\(prefix) • \(trimmed)"
    }

    func toSong() -> Song? {
        guard kind == .song, let videoId, !videoId.isEmpty else { return nil }
        return Song(
            videoId: videoId,
            title: title,
            artist: subtitle,
            thumbnailUrl: artworkURL,
            durationText: durationText,
            artistId: artistId,
            albumId: albumId,
            albumName: albumName,
            isVideo: isVideo ?? false,
            isExplicit: isExplicit
        )
    }

    static func song(_ song: Song) -> RecentSearchItem {
        RecentSearchItem(
            kind: .song,
            id: "song:\(song.videoId)",
            title: song.title,
            subtitle: song.artist,
            artworkURL: song.thumbnailUrl,
            videoId: song.videoId,
            browseId: nil,
            durationText: song.durationText,
            artistId: song.artistId,
            albumId: song.albumId,
            albumName: song.albumName,
            isVideo: song.isVideo,
            isExplicit: song.isExplicit
        )
    }

    static func browse(_ item: BrowseItem) -> RecentSearchItem {
        let resolvedType: BrowseType = item.type == .other ? BrowseType.of(item.browseId) : item.type
        let kind: Kind
        switch resolvedType {
        case .artist: kind = .artist
        case .album: kind = .album
        case .playlist, .other: kind = .playlist
        }
        return RecentSearchItem(
            kind: kind,
            id: "\(kind.rawValue):\(item.browseId)",
            title: item.title,
            subtitle: item.subtitle,
            artworkURL: item.thumbnailUrl,
            videoId: nil,
            browseId: item.browseId,
            durationText: nil,
            artistId: nil,
            albumId: nil,
            albumName: nil,
            isVideo: nil,
            isExplicit: item.explicit
        )
    }

    static func saved(_ saved: SavedCollection) -> RecentSearchItem {
        let resolvedType = BrowseType.of(saved.browseId)
        let kind: Kind
        switch resolvedType {
        case .artist: kind = .artist
        case .album: kind = .album
        case .playlist, .other: kind = .playlist
        }
        return RecentSearchItem(
            kind: kind,
            id: "\(kind.rawValue):\(saved.browseId)",
            title: saved.title,
            subtitle: saved.subtitle,
            artworkURL: saved.thumbnailUrl,
            videoId: nil,
            browseId: saved.browseId,
            durationText: nil,
            artistId: nil,
            albumId: nil,
            albumName: nil,
            isVideo: nil,
            isExplicit: nil
        )
    }
}

@MainActor
final class RecentSearchStore: ObservableObject {
    static let shared = RecentSearchStore()

    @Published private(set) var items: [RecentSearchItem] = []

    private let storageKey = "opentune.search.recentItems.v1"
    private let maxItems = 20

    private init() {
        load()
    }

    func record(_ item: RecentSearchItem) {
        items.removeAll { $0.id == item.id }
        items.insert(item, at: 0)
        if items.count > maxItems {
            items.removeLast(items.count - maxItems)
        }
        save()
    }

    func remove(_ item: RecentSearchItem) {
        items.removeAll { $0.id == item.id }
        save()
    }

    func clear() {
        items.removeAll()
        save()
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([RecentSearchItem].self, from: data) else {
            items = []
            return
        }
        items = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }
}

private struct AskPromptPreset: Identifiable, Hashable {
    let id: String
    let title: String
    let icon: String
    let detailedPrompt: String
}

struct SearchView: View {
    @PlayerHandle private var player
    @EnvironmentObject private var library: Library
    @Environment(\.openRoute) private var openRoute
    @Environment(\.openSettings) private var openSettings

    /// Bumped by RootView whenever Search should be focused (Cmd-F, deep link, App Intent).
    let focusToken: Int
    /// Whether the Search destination is currently the selected one.
    let isActive: Bool

    @AppStorage("discovery.personalizationEnabled") private var personalizationEnabled = true

    @State private var query = ""
    @State private var scope: SearchScope = .all
    @State private var isSearchPresented = false
    @State private var showAskForMusic = false
    /// Once the page has scrolled, the top holds the search field and nothing
    /// else: Ask for Music, Radio and the title come back at the resting top.
    @State private var isScrolledAway = false
    @State private var results: [SearchResult] = []
    @State private var suggestions: [String] = []
    @State private var kitSearchSuggestions: [Song] = []
    @State private var searching = false
    @State private var structuredError: StructuredNetworkError?
    @State private var searched = ""
    @State private var isOnline = true
    @State private var searchTask: Task<Void, Never>?
    @State private var requestToken = 0
    @State private var resultsKey = ""
    @State private var continuation: String?
    @State private var loadingMore = false
    @State private var loadMoreError = false
    @State private var browseShelves: [HomeShelf] = []
    @State private var selectedBrowseShelf: HomeShelf?
    @State private var librarySearchMemo = LibrarySearchMemo()
    @State private var lastSeenFocusToken = 0

    // Discover (browse) state, folded in from the former Discover tab.
    @State private var intelligenceQuery = ""
    @State private var selectedPresetID: String?
    @State private var intelligenceResult: LibraryQueryResult?
    @State private var kitAskSongIds: Set<String> = []
    @State private var runningIntelligence = false
    @State private var savedPlaylistBanner: String?
    @State private var pulseIntelligence = false
    @FocusState private var promptFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var recentSearches = RecentSearchStore.shared
    @ObservedObject private var rediscover = RediscoverStore.shared
    @ObservedObject private var offlineMixes = OfflineMixStore.shared
    @ObservedObject private var userChoices = UserMusicChoicesCoordinator.shared
    @State private var selectedTrackSet: TrackCollectionSelection?
    @State private var mixListSheet: MixListSelection?

    private let askPresets: [AskPromptPreset] = [
        AskPromptPreset(
            id: "late-night-drive",
            title: "Late Night Drive",
            icon: "moon.stars.fill",
            detailedPrompt: "Moody, atmospheric late-night synthwave, dark R&B, and nocturnal indie electronic with warm analog basslines, lush reverb, mid-tempo 95-110 BPM groove, and introspective vocals for a midnight highway drive"
        ),
        AskPromptPreset(
            id: "deep-focus",
            title: "Deep Focus",
            icon: "brain.head.profile",
            detailedPrompt: "Minimalist instrumental ambient, neo-classical piano, warm lo-fi downtempo beats, and subtle modular textures with steady 70-90 BPM pacing, zero jarring vocals, and spacious acoustics for deep concentration"
        ),
        AskPromptPreset(
            id: "golden-hour",
            title: "Golden Hour",
            icon: "sun.horizon.fill",
            detailedPrompt: "Warm, sun-drenched indie pop, soulful funk, and breezy yacht-rock grooves with crisp acoustic guitars, Rhodes electric piano, uplifting 100-115 BPM rhythm, and nostalgic late-afternoon summer energy"
        ),
        AskPromptPreset(
            id: "workout-surge",
            title: "Workout Surge",
            icon: "flame.fill",
            detailedPrompt: "High-octane hip-hop, driving electronic dance, and punchy alt-rock anthems with heavy sub-bass, crisp percussion, relentless 125-145 BPM tempo, and adrenaline-fueled momentum"
        ),
        AskPromptPreset(
            id: "rainy-acoustic",
            title: "Rainy Day Acoustic",
            icon: "cloud.rain.fill",
            detailedPrompt: "Intimate acoustic folk, tender singer-songwriter ballads, and stripped-back chamber indie with fingerpicked guitar, soft cello, hushed vocals, and reflective, cozy melancholic warmth"
        ),
        AskPromptPreset(
            id: "sunday-morning",
            title: "Sunday Morning",
            icon: "cup.and.saucer.fill",
            detailedPrompt: "Easygoing neo-soul, classic Motown warmth, mellow jazz-hop, and laid-back acoustic grooves with velvety horns, gentle shuffle drums, and relaxed weekend-morning optimism"
        ),
        AskPromptPreset(
            id: "indie-discovery",
            title: "Indie Discovery",
            icon: "sparkles",
            detailedPrompt: "Fresh, eclectic alternative indie, dream pop, and bedroom electronic cuts with shimmering chorus guitars, creative synth hooks, and understated, forward-looking production"
        ),
        AskPromptPreset(
            id: "after-hours-jazz",
            title: "After Hours Jazz",
            icon: "music.quarternote.3",
            detailedPrompt: "Smoky late-night jazz, cool hard bop, and modern nu-jazz with upright bass, brushed snare, expressive saxophone, and warm Rhodes chords for an intimate lounge atmosphere"
        ),
        AskPromptPreset(
            id: "new-for-me",
            title: "New For Me",
            icon: "wand.and.stars",
            detailedPrompt: "Fresh discovery tracks tailored to my taste profile, blending unfamiliar artists with familiar sonic textures, modern production, and standout melodies I haven't played yet"
        ),
        AskPromptPreset(
            id: "forgotten-favorites",
            title: "Forgotten Favorites",
            icon: "clock.arrow.trianglehead.counterclockwise.rotate.90",
            detailedPrompt: "Deep cuts and beloved tracks from my listening history that I haven't played recently, bringing back nostalgic favorites and overlooked gems"
        )
    ]

    private final class LibrarySearchMemo {
        var key = ""
        var songs: [Song] = []
        var playlists: [LocalPlaylist] = []
        var saved: [SavedCollection] = []
    }

    private var filteredOnlineResults: [SearchResult] {
        switch scope {
        case .all:
            return results
        case .songs:
            return results.filter {
                if case .topTrack = $0 { return true }
                if case .track = $0 { return true }
                return false
            }
        case .albums:
            return results.filter {
                if case let .browse(item) = $0 { return item.type == .album }
                return false
            }
        case .artists:
            return results.filter {
                if case let .browse(item) = $0 { return item.type == .artist }
                return false
            }
        case .playlists:
            return results.filter {
                if case let .browse(item) = $0 { return item.type == .playlist }
                return false
            }
        case .inLibrary:
            return []
        }
    }

    private var allLibrarySongsDeduplicated: [Song] { library.allLibrarySongs }

    private func resolvedLibraryMatches(for rawQuery: String) -> (songs: [Song], playlists: [LocalPlaylist], saved: [SavedCollection]) {
        let q = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return ([], [], []) }
        let key = "\(library.revision)|\(q)"
        if librarySearchMemo.key == key {
            return (librarySearchMemo.songs, librarySearchMemo.playlists, librarySearchMemo.saved)
        }
        let rankedSongs = FuzzyMatcher.rank(allLibrarySongsDeduplicated, query: q) { song in
            [song.title, song.artist, song.albumName ?? "", song.genre ?? ""]
        }
        let rankedPlaylists = FuzzyMatcher.rank(library.playlists, query: q) { [$0.name, $0.description ?? ""] }
        let rankedSaved = FuzzyMatcher.rank(library.saved, query: q) { [$0.title, $0.subtitle] }
        librarySearchMemo.key = key
        librarySearchMemo.songs = rankedSongs
        librarySearchMemo.playlists = rankedPlaylists
        librarySearchMemo.saved = rankedSaved
        return (rankedSongs, rankedPlaylists, rankedSaved)
    }

    private var matchingRecentItems: [RecentSearchItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        return Array(
            recentSearches.items.filter {
                $0.title.localizedCaseInsensitiveContains(q) || $0.subtitle.localizedCaseInsensitiveContains(q)
            }
            .prefix(3)
        )
    }

    var body: some View {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)

        VStack(spacing: 0) {
            if isSearchPresented || !trimmedQuery.isEmpty || !searched.isEmpty {
                scopeBar
            }

            searchResultsList(trimmedQuery: trimmedQuery)
        }
        .background(AppTheme.background)
        .sheet(isPresented: $showAskForMusic) {
            askForMusicSheet
        }
        .sheet(item: $selectedBrowseShelf) { shelf in
            ShelfFullListView(title: shelf.title, items: shelf.items) { item in
                openShelfItem(item)
            }
        }
        .sheet(item: $mixListSheet) { selection in
            MixListView(title: selection.title, mixes: selection.mixes)
        }
        .sheet(item: $selectedTrackSet) { selection in
            NavigationStack {
                TrackCollectionDetailView(
                    title: selection.title,
                    subtitle: selection.subtitle,
                    songs: selection.songs
                )
            }
        }
        .navigationTitle(isScrolledAway ? "" : "Search")
        .searchable(
            text: $query,
            isPresented: $isSearchPresented,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: scope == .inLibrary ? "Search your library" : "Songs, albums, artists"
        )
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .onSubmit(of: .search) {
            submit()
        }
        .toolbar {
            searchToolbar
        }
        .onReceive(NotificationCenter.default.publisher(for: .openTuneFocusSearch)) { _ in
            DispatchQueue.main.async { consumePendingQuery() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            if isSearchPresented && !showAskForMusic && query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                isSearchPresented = false
            }
        }
        .onAppear {
            applyFocusTokenIfNeeded()
            if isActive {
                consumePendingQuery()
            }
        }
        .onChange(of: focusToken) { _, _ in
            applyFocusTokenIfNeeded()
        }
        .onChange(of: isActive) { _, active in
            if active {
                applyFocusTokenIfNeeded()
            } else {
                promptFocused = false
                if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    isSearchPresented = false
                }
            }
        }
        .onChange(of: isSearchPresented) { _, presented in
            if !presented {
                cancelInFlightSearch()
                query = ""
                searched = ""
                results = []
                continuation = nil
                resultsKey = ""
                suggestions = []
                kitSearchSuggestions = []
                structuredError = nil
            }
        }
        .onChange(of: query) { _, q in
            if q.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                cancelInFlightSearch()
                searched = ""
                results = []
                continuation = nil
                resultsKey = ""
                suggestions = []
                kitSearchSuggestions = []
                structuredError = nil
            }
        }
        .onChange(of: scope) { _, newScope in
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard newScope != .inLibrary, !trimmed.isEmpty else {
                cancelInFlightSearch()
                return
            }
            performSearch(trimmed)
        }
        .task(id: query) {
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, scope != .inLibrary else {
                suggestions = []
                return
            }
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            let online = await NetworkMonitor.shared.isOnline
            guard !Task.isCancelled else { return }
            guard online else {
                suggestions = []
                return
            }
            async let fetchedSuggestions = (try? await MusicCatalogSearch.shared.suggestions(trimmed)) ?? []
            if resultsKey != Self.key(trimmed, scope) {
                performSearch(trimmed)
            }
            let fetched = await fetchedSuggestions
            guard !Task.isCancelled, query.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed else { return }
            suggestions = fetched
        }
        .task {
            for await status in await NetworkMonitor.shared.updates() {
                isOnline = status.isConnected
            }
        }
        .task {
            rediscover.activate()
            await library.refreshPersonalizedDiscovery()
            userChoices.activate(library: library)
            await userChoices.refresh(library: library)
        }
        .onChange(of: library.revision) { _, _ in
            Task { await userChoices.refresh(library: library) }
        }
    }

    @ViewBuilder
    private func searchResultsList(trimmedQuery: String) -> some View {
        List {
            suggestionsSection

            if isSearchPresented && trimmedQuery.isEmpty {
                activeSearchRecentSearchesSection
            } else if query.isEmpty, searched.isEmpty {
                userMusicChoicesSections
                discoverBrowseSections
                recentSearchesSection
                browseCategoriesSection
            } else if scope == .inLibrary {
                librarySearchResultsSection
            } else if !isOnline && !trimmedQuery.isEmpty {
                Label("You're offline — showing matches from your library.", systemImage: "wifi.slash")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(AppTheme.subtle)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                librarySearchResultsSection
            } else if searching && filteredOnlineResults.isEmpty {
                ContentUnavailableView {
                    ProgressView("Searching…")
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else if let structuredError, structuredError != .offline {
                ContentUnavailableView {
                    Label("Couldn't search", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(structuredError.userMessage)
                } actions: {
                    Button("Try again") { submit() }
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else if !searched.isEmpty && filteredOnlineResults.isEmpty {
                ContentUnavailableView(
                    "Nothing found for “\(searched)”",
                    systemImage: "magnifyingglass",
                    description: Text(scope == .all ? "Try a different spelling or search In Library." : "Try switching the filter to All.")
                )
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else {
                onlineSearchResultsSection
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .bottomScrollClearance()
        // 0 at the resting top, 2 once scrolled, 1 in between (which changes
        // nothing, so the bar cannot flicker at the boundary).
        .onScrollGeometryChange(for: Int.self) { geometry in
            let distance = geometry.contentOffset.y + geometry.contentInsets.top
            return distance <= 8 ? 0 : (distance >= 36 ? 2 : 1)
        } action: { _, zone in
            guard zone != 1, isScrolledAway != (zone == 2) else { return }
            withAnimation(.easeOut(duration: 0.2)) { isScrolledAway = zone == 2 }
        }
        .refreshable {
            await library.refreshPersonalizedDiscovery(force: true)
            await rediscover.refreshAndWait(force: true)
            await userChoices.refresh(library: library, force: true)
        }
    }

    @ViewBuilder
    private var onlineSearchResultsSection: some View {
        if !kitSearchSuggestions.isEmpty {
            Section("Because You Searched for \(searched)") {
                ForEach(kitSearchSuggestions, id: \.videoId) { song in
                    SongRow(song: song) {
                        recentSearches.record(.song(song))
                        Task { await UserMusicRecommendationManager.shared.recordOutcome(for: song, outcome: .selected) }
                        player.play([song], source: .named(String(localized: "Search"), icon: "magnifyingglass"))
                    }
                    .listRowBackground(Color.clear)
                }
            }
        }
        ForEach(filteredOnlineResults) { r in
            row(r)
                .listRowBackground(Color.clear)
        }
        if continuation != nil {
            HStack {
                Spacer()
                if loadingMore {
                    ProgressView("Loading more…")
                } else if loadMoreError {
                    Button("Couldn't load more — Try again") {
                        loadMoreError = false
                        loadMore()
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(AppTheme.textAccent)
                } else {
                    ProgressView("Loading more…")
                }
                Spacer()
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .onAppear { if !loadMoreError { loadMore() } }
        }
    }

    @ViewBuilder
    private var askForMusicSheet: some View {
        NavigationStack {
            ZStack {
                askSheetAmbientGlow
                ScrollView {
                    askSection
                        .padding(.vertical, AppSpacing.md)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .background(AppTheme.background)
            .navigationTitle("Ask for Music")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        showAskForMusic = false
                    }
                    .liquidGlassButton()
                }
            }
        }
        .presentationDetents([.medium])
        .presentationBackground(.ultraThinMaterial)
    }

    @ToolbarContentBuilder
    private var searchToolbar: some ToolbarContent {
        if !isScrolledAway {
            searchToolbarActions
        }
    }

    @ToolbarContentBuilder
    private var searchToolbarActions: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                Haptics.selection()
                showAskForMusic = true
            } label: {
                IntelligenceSymbol(size: 18)
            }
            .accessibilityLabel("Ask for Music")
            .accessibilityIdentifier("search-ask-for-music")
        }

        ToolbarSpacer(.fixed, placement: .topBarTrailing)

        ToolbarItem(placement: .topBarTrailing) {
            Button {
                Haptics.selection()
                openRoute?(.radio)
            } label: {
                Label("Radio", systemImage: "dot.radiowaves.left.and.right")
            }
            .accessibilityLabel("Radio")
            .accessibilityIdentifier("search-radio")
        }
    }

    @ViewBuilder
    private var activeSearchRecentSearchesSection: some View {
        if recentSearches.items.isEmpty {
            ContentUnavailableView(
                "No recent searches",
                systemImage: "clock.arrow.circlepath",
                description: Text("Search for songs, albums, artists, or playlists.")
            )
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        } else {
            recentSearchesSection
        }
    }

    @ViewBuilder
    private var suggestionsSection: some View {
        if isSearchPresented, scope != .inLibrary, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let recents = matchingRecentItems
            let recentTitles = Set(recents.map { $0.title.lowercased() })
            let remote = Array(suggestions.filter { !recentTitles.contains($0.lowercased()) }.prefix(max(0, 6 - recents.count)))
            if !recents.isEmpty || !remote.isEmpty {
                Section {
                    ForEach(recents) { item in
                        recentSearchRow(item)
                    }
                    ForEach(remote, id: \.self) { text in
                        suggestionRow(text, systemImage: "magnifyingglass")
                    }
                }
                .listRowBackground(Color.clear)
            }
        }
    }

    private func suggestionRow(_ text: String, systemImage: String) -> some View {
        Button {
            Haptics.selection()
            query = text
            submit()
        } label: {
            HStack(spacing: AppSpacing.sm) {
                Image(systemName: systemImage)
                    .foregroundStyle(AppTheme.subtle)
                    .frame(width: 22)
                Text(text)
                    .foregroundStyle(AppTheme.primaryText)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.left")
                    .font(.caption)
                    .foregroundStyle(AppTheme.tertiaryText)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var browseCategoriesSection: some View {
        Group {
            if !browseShelves.isEmpty {
                Section("Browse") {
                    ForEach(browseShelves) { shelf in
                        Button {
                            selectedBrowseShelf = shelf
                        } label: {
                            HStack(spacing: AppSpacing.sm) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(shelf.title)
                                        .font(.body.weight(.medium))
                                        .foregroundStyle(AppTheme.primaryText)
                                        .lineLimit(2)
                                    if !shelf.strapline.isEmpty {
                                        Text(shelf.strapline)
                                            .font(.caption)
                                            .foregroundStyle(AppTheme.subtle)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer()
                                Image(systemName: "chevron.forward")
                                    .foregroundStyle(AppTheme.subtle)
                            }
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Color.clear)
                    }
                }
            }
            // No empty state here: the Browse section is one of several
            // sections on this page (DJ, Ask for Music, Mood Stations), so
            // a full "Search OpenTune" placeholder below them reads as if
            // the whole page were empty while shelves are still loading or
            // offline. The section simply appears once shelves arrive.
        }
        .task {
            guard browseShelves.isEmpty else { return }
            if let cached = await MusicRepository.cachedHome(allowStale: true) {
                browseShelves = cached.shelves
                if cached.isFresh { return }
            }
            if let page = try? await MusicRepository.home() {
                browseShelves = page.shelves
            }
        }
    }

    // MARK: - Discover (browse state)

    /// The former Discover tab, folded into the empty-query browse state.
    /// Each section is wrapped in a plain container row so the NavigationLinks
    /// inside (Mood Stations, Rediscover, Offline Mix) keep working
    /// without the List adding its own disclosure chevron to the row.
    /// Rows generated by UserMusicChoicesEngine from real listening data.
    /// The engine only emits a row when it has songs to back it, so an empty
    /// library or a paused personalization switch shows nothing extra.
    @ViewBuilder
    private var userMusicChoicesSections: some View {
        if personalizationEnabled {
            ForEach(userChoices.sections) { section in
                discoverRow {
                    UserMusicChoicesShelfView(
                        section: section,
                        onSeeAllCollection: { selectedTrackSet = $0 },
                        onSeeAllBrowse: { title, items in
                            selectedBrowseShelf = HomeShelf(title: title, items: items)
                        }
                    )
                }
            }
        }
    }

    @ViewBuilder
    private var discoverBrowseSections: some View {
        discoverRow { MoodStationsSection() }
        if personalizationEnabled {
            if !library.intelligentMixes.isEmpty {
                discoverRow { mixesSection }
            }
            if !rediscover.collections.isEmpty {
                discoverRow { RediscoverSection() }
            }
            if !smartCollections.isEmpty {
                discoverRow { collectionsSection }
            }
        } else {
            discoverRow { personalizationPausedCard }
        }
        if !offlineMixes.mixes.isEmpty {
            discoverRow { OfflineMixSection() }
        }
    }

    private func discoverRow<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
            .listRowInsets(EdgeInsets(top: AppSpacing.sm, leading: 0, bottom: AppSpacing.sm, trailing: 0))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }

    private var askSheetAmbientGlow: some View {
        ZStack {
            Circle()
                .fill(AppTheme.intelligenceGradient)
                .frame(width: 280, height: 280)
                .blur(radius: 90)
                .opacity(runningIntelligence ? 0.24 : 0.14)
                .offset(x: -90, y: -150)

            Circle()
                .fill(AppTheme.accent.opacity(0.35))
                .frame(width: 240, height: 240)
                .blur(radius: 85)
                .opacity(runningIntelligence ? 0.22 : 0.12)
                .offset(x: 110, y: 120)
        }
        .animation(.easeInOut(duration: 0.45), value: runningIntelligence)
        .allowsHitTesting(false)
        .ignoresSafeArea()
    }

    private var askSection: some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            HStack(spacing: AppSpacing.sm) {
                ZStack {
                    Circle()
                        .fill(AppTheme.intelligenceGradient.opacity(0.16))
                        .frame(width: 40, height: 40)
                        .scaleEffect(runningIntelligence && !reduceMotion && pulseIntelligence ? 1.16 : 1.0)
                        .opacity(runningIntelligence && !reduceMotion && pulseIntelligence ? 0.45 : 0.9)
                    IntelligenceSymbol(size: 20)
                        .scaleEffect(runningIntelligence && !reduceMotion && pulseIntelligence ? 1.08 : 1.0)
                }
                .liquidGlass(in: Circle())

                VStack(alignment: .leading, spacing: 2) {
                    Text("Ask for Music")
                        .font(.headline)
                        .foregroundStyle(AppTheme.primaryText)
                        .accessibilityAddTraits(.isHeader)
                    Text("Describe a mood, tempo, era, or activity")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                }
                Spacer(minLength: 0)
            }

            promptField

            ScrollView(.horizontal, showsIndicators: false) {
                LiquidGlassContainer(spacing: AppSpacing.xs) {
                    HStack(spacing: AppSpacing.xs) {
                        ForEach(askPresets) { preset in
                            let isSelected = selectedPresetID == preset.id
                            Button {
                                Haptics.selection()
                                selectedPresetID = preset.id
                                intelligenceQuery = preset.title
                                Task { await runIntelligenceSearch(customPrompt: preset.detailedPrompt) }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: preset.icon)
                                        .font(.caption.weight(.semibold))
                                    Text(preset.title)
                                        .font(.subheadline.weight(.semibold))
                                }
                                .foregroundStyle(isSelected ? AppTheme.textAccent : AppTheme.primaryText)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .frame(minHeight: 40)
                                .liquidGlass(
                                    in: Capsule(),
                                    tint: isSelected ? AppTheme.accent.opacity(0.28) : nil,
                                    interactive: true
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                        }
                    }
                }
            }
            .scrollClipDisabled()

            if runningIntelligence {
                askSearchingStatusView
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            }

            if let result = intelligenceResult {
                intelligenceResult(result)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            if let savedPlaylistBanner {
                Label(savedPlaylistBanner, systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppTheme.success)
                    .padding(.horizontal, AppSpacing.md)
                    .padding(.vertical, AppSpacing.sm)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .liquidGlass(in: Capsule(), tint: AppTheme.success.opacity(0.18))
            }
        }
        .padding(AppSpacing.md)
        .clipShape(RoundedRectangle(cornerRadius: AppRadius.xl, style: .continuous))
        .intelligenceCard()
        .padding(.horizontal)
        .onChange(of: runningIntelligence) { _, active in
            if active && !reduceMotion {
                withAnimation(.easeInOut(duration: 0.95).repeatForever(autoreverses: true)) {
                    pulseIntelligence = true
                }
            } else {
                withAnimation(.easeOut(duration: 0.2)) {
                    pulseIntelligence = false
                }
            }
        }
    }

    private var askSearchingStatusView: some View {
        TimelineView(.periodic(from: .now, by: 0.45)) { context in
            let tick = Int(context.date.timeIntervalSinceReferenceDate / 0.45) % 4
            let dots = String(repeating: ".", count: tick)
            HStack(spacing: AppSpacing.sm) {
                IntelligenceSymbol(size: 16)
                    .opacity(reduceMotion ? 1.0 : (tick.isMultiple(of: 2) ? 1.0 : 0.55))
                    .animation(.easeInOut(duration: 0.4), value: tick)
                Text("Curating your music\(dots)")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(AppTheme.primaryText)
                    .monospacedDigit()
                Spacer(minLength: 0)
            }
            .padding(.horizontal, AppSpacing.md)
            .padding(.vertical, 10)
            .liquidGlass(in: Capsule(), tint: AppTheme.accent.opacity(0.14))
        }
    }

    private var promptField: some View {
        HStack(spacing: AppSpacing.xs) {
            TextField("Try “midnight synthwave drive” or “warm acoustic”", text: $intelligenceQuery)
                .textFieldStyle(.plain)
                .submitLabel(.search)
                .focused($promptFocused)
                .onChange(of: intelligenceQuery) { _, newValue in
                    if let selectedPresetID,
                       let preset = askPresets.first(where: { $0.id == selectedPresetID }),
                       preset.title != newValue {
                        self.selectedPresetID = nil
                    }
                }
                .onSubmit {
                    Task { await runIntelligenceSearch() }
                }

            if runningIntelligence {
                ProgressView()
                    .controlSize(.small)
                    .padding(.trailing, 4)
            } else if !intelligenceQuery.isEmpty {
                Button {
                    intelligenceQuery = ""
                    selectedPresetID = nil
                    intelligenceResult = nil
                    kitAskSongIds = []
                    savedPlaylistBanner = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(AppTheme.subtle)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear prompt")

                Button {
                    Task { await runIntelligenceSearch() }
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title2)
                        .foregroundStyle(AppTheme.textAccent)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .disabled(intelligenceQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("Ask for music")
            }
        }
        .padding(.horizontal, AppSpacing.md)
        .frame(minHeight: 48)
        .liquidGlass(in: Capsule(), tint: promptFocused ? AppTheme.accent.opacity(0.14) : nil, interactive: true)
    }

    private func intelligenceResult(_ result: LibraryQueryResult) -> some View {
        let primarySongs = result.recommendedSongs.isEmpty ? result.matchedSongs : result.recommendedSongs
        let selectedPresetTitle = selectedPresetID.flatMap { id in askPresets.first(where: { $0.id == id })?.title }
        let defaultTitle = result.generatedPlaylists.first?.title ?? selectedPresetTitle ?? intelligenceQuery.capitalized

        return VStack(alignment: .leading, spacing: AppSpacing.md) {
            HStack(alignment: .top, spacing: AppSpacing.sm) {
                VStack(alignment: .leading, spacing: 2) {
                    if !primarySongs.isEmpty {
                        Text(defaultTitle)
                            .font(.headline)
                            .foregroundStyle(AppTheme.primaryText)
                    }
                    Text(result.explanation)
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.subtle)
                    if result.usedFoundationModels {
                        Label("Apple Intelligence", systemImage: "apple.intelligence")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(AppTheme.intelligenceGradient)
                            .padding(.top, 2)
                    }
                }
                Spacer(minLength: 0)
                if !primarySongs.isEmpty {
                    HStack(spacing: AppSpacing.xs) {
                        Button {
                            saveResultAsPlaylist(result)
                        } label: {
                            Image(systemName: "plus")
                                .font(.body.weight(.semibold))
                                .frame(width: 44, height: 44)
                        }
                        .liquidGlassButton(prominent: false)
                        .foregroundStyle(AppTheme.primaryText)
                        .accessibilityLabel("Save as playlist")

                        Button {
                            Haptics.impact(.light)
                            recordAskSelections(in: primarySongs)
                            player.play(primarySongs, source: .named(String(localized: "Ask for Music"), icon: "sparkles"))
                        } label: {
                            Image(systemName: "play.fill")
                                .font(.body.weight(.bold))
                                .frame(width: 44, height: 44)
                        }
                        .liquidGlassButton(prominent: true, tint: AppTheme.accent)
                        .foregroundStyle(AppTheme.onAccentGlyph)
                        .accessibilityLabel("Play \(primarySongs.count) songs")
                    }
                }
            }

            if primarySongs.isEmpty {
                Text("No matching tracks found. Try another mood, artist, or genre.")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.subtle)
            } else {
                VStack(spacing: AppSpacing.xs) {
                    ForEach(Array(primarySongs.prefix(5)).indexed) { entry in
                        SongRow(song: entry.song) {
                            recordAskSelection(entry.song)
                            player.play(primarySongs, from: entry.index, source: .named(String(localized: "Ask for Music"), icon: "sparkles"))
                        }
                    }
                }

                if primarySongs.count > 5 {
                    Button {
                        selectedTrackSet = TrackCollectionSelection(
                            title: defaultTitle,
                            subtitle: result.explanation,
                            songs: primarySongs
                        )
                    } label: {
                        HStack {
                            Text("See all \(primarySongs.count) tracks")
                            Spacer()
                            Image(systemName: "chevron.forward")
                                .font(.caption.weight(.semibold))
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textAccent)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(AppSpacing.md)
        .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous))
    }

    private var mixesSection: some View {
        ShelfSection(title: "Made For You", seeAll: {
            mixListSheet = MixListSelection(title: "Made For You", mixes: library.intelligentMixes.map(MixListEntry.init(mix:)))
        }) {
            ForEach(library.intelligentMixes) { mix in
                Button {
                    Haptics.selection()
                    selectedTrackSet = TrackCollectionSelection(
                        title: mix.title,
                        subtitle: mix.subtitle,
                        songs: mix.songs
                    )
                } label: {
                    MixCard(title: mix.title, subtitle: mix.subtitle, songs: mix.songs)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var smartCollections: [AutomaticCollection] {
        guard !rediscover.collections.isEmpty else { return library.automaticCollections }
        return library.automaticCollections.filter { $0.type != .forgottenFavorites && $0.type != .rediscover }
    }

    private var collectionsSection: some View {
        let collections = smartCollections
        return ShelfSection(title: "Smart Collections", seeAll: {
            mixListSheet = MixListSelection(title: "Smart Collections", mixes: collections.map(MixListEntry.init(collection:)))
        }) {
            ForEach(collections) { collection in
                Button {
                    Haptics.selection()
                    selectedTrackSet = TrackCollectionSelection(
                        title: collection.title,
                        subtitle: collection.subtitle,
                        songs: collection.songs
                    )
                } label: {
                    MixCard(title: collection.title, subtitle: collection.subtitle, songs: collection.songs)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var personalizationPausedCard: some View {
        Button {
            openSettings?()
        } label: {
            HStack(spacing: AppSpacing.sm) {
                Image(systemName: "sparkles.rectangle.stack")
                    .font(.title3)
                    .foregroundStyle(AppTheme.subtle)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Personalization is paused")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.primaryText)
                    Text("Enable personalization in Settings to see custom mixes and smart collections.")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                        .multilineTextAlignment(.leading)
                }
                Spacer()
                Image(systemName: "chevron.forward")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.subtle)
            }
            .padding(AppSpacing.md)
            .background(AppTheme.card, in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous))
        }
        .buttonStyle(.plain)
        .padding(.horizontal)
        .accessibilityLabel("Personalization is paused. Open Settings to enable personalization.")
    }

    private func runIntelligenceSearch(customPrompt: String? = nil) async {
        let activePresetPrompt = selectedPresetID.flatMap { id in
            askPresets.first(where: { $0.id == id })?.detailedPrompt
        }
        let rawPrompt = customPrompt ?? activePresetPrompt ?? intelligenceQuery
        let prompt = rawPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, !runningIntelligence else { return }
        promptFocused = false
        withAnimation(.easeInOut(duration: 0.2)) {
            runningIntelligence = true
            savedPlaylistBanner = nil
        }
        defer {
            withAnimation(.easeInOut(duration: 0.2)) {
                runningIntelligence = false
            }
        }

        var result = await LibraryIntelligence.searchWithIntelligence(prompt, in: library.intelligenceStore)
        let seed = result.recommendedSongs.first ?? result.matchedSongs.first
        let existingIds = Set((result.recommendedSongs + result.matchedSongs).map(\.videoId))
        let kitResults = await UserMusicRecommendationManager.shared.askForMusicRecommendations(
            seed: seed,
            excluding: existingIds,
            limit: 12
        )
        kitAskSongIds = Set(kitResults.map { $0.song.videoId })
        if !kitResults.isEmpty {
            var seen = Set<String>()
            let primary = (result.recommendedSongs.isEmpty ? result.matchedSongs : result.recommendedSongs)
            result.recommendedSongs = (primary + kitResults.map(\.song)).filter { seen.insert($0.videoId).inserted }
        }
        withAnimation(.easeInOut(duration: 0.25)) { intelligenceResult = result }
    }

    private func recordAskSelection(_ song: Song) {
        guard kitAskSongIds.remove(song.videoId) != nil else { return }
        Task { await UserMusicRecommendationManager.shared.recordOutcome(for: song, outcome: .selected) }
    }

    private func recordAskSelections(in songs: [Song]) {
        for song in songs { recordAskSelection(song) }
    }

    private func saveResultAsPlaylist(_ result: LibraryQueryResult) {
        let songsToSave = result.recommendedSongs.isEmpty ? result.matchedSongs : result.recommendedSongs
        guard !songsToSave.isEmpty else { return }
        recordAskSelections(in: songsToSave)
        let selectedPresetTitle = selectedPresetID.flatMap { id in askPresets.first(where: { $0.id == id })?.title }
        let trimmed = intelligenceQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = result.generatedPlaylists.first?.title ?? selectedPresetTitle ?? (trimmed.isEmpty ? "New Playlist" : trimmed.capitalized)
        library.createPlaylist(name, songs: songsToSave)
        Haptics.notification(.success)
        savedPlaylistBanner = "Saved “\(name)” with \(songsToSave.count) songs"
    }

    private var scopeBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: AppSpacing.xs) {
                ForEach(SearchScope.allCases) { item in
                    FilterChip(title: item.rawValue, isSelected: scope == item) {
                        scope = item
                    }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("search-scope-\(item.rawValue.lowercased().replacingOccurrences(of: " ", with: "-"))")
                }
            }
            .padding(.horizontal)
            .padding(.vertical, AppSpacing.xs)
        }
    }

    @ViewBuilder
    private var recentSearchesSection: some View {
        if !recentSearches.items.isEmpty {
            Section {
                ForEach(Array(recentSearches.items.prefix(10))) { item in
                    recentSearchRow(item)
                        .swipeActions {
                            Button(role: .destructive) {
                                recentSearches.remove(item)
                            } label: {
                                Label("Remove", systemImage: "xmark")
                            }
                        }
                }
            } header: {
                HStack {
                    Text("Recent searches")
                    Spacer()
                    Button("Clear", role: .destructive) {
                        recentSearches.clear()
                    }
                    .font(.caption)
                    .tint(AppTheme.destructive)
                    .accessibilityLabel("Clear recent searches")
                }
            }
            .listRowBackground(Color.clear)
        }
    }

    private func recentSearchRow(_ item: RecentSearchItem) -> some View {
        Button {
            Haptics.selection()
            openRecentItem(item)
        } label: {
            HStack(spacing: AppSpacing.sm) {
                Artwork(url: item.artworkURL, circle: item.kind == .artist)
                    .frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(AppTheme.primaryText)
                        .lineLimit(1)
                    SubtitleLine(text: item.typeLabel, explicit: item.isExplicit == true, font: .caption)
                }
                Spacer(minLength: 0)
                Image(systemName: item.kind == .song ? "play.circle.fill" : "chevron.forward")
                    .font(item.kind == .song ? .title3 : .body)
                    .foregroundStyle(item.kind == .song ? AppTheme.textAccent : AppTheme.subtle)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(item.title), \(item.typeLabel)")
    }

    private func openRecentItem(_ item: RecentSearchItem) {
        recentSearches.record(item)
        if let song = item.toSong() {
            player.play([song], source: .named(String(localized: "Search"), icon: "magnifyingglass"))
        } else if let browseId = item.browseId {
            openRoute?(.of(browseId: browseId, title: item.title))
        }
    }

    @ViewBuilder
    private var librarySearchResultsSection: some View {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = resolvedLibraryMatches(for: trimmed)
        let offlineLibrarySongs = matches.songs
        let offlineLibraryPlaylists = matches.playlists
        let offlineLibrarySaved = matches.saved
        if trimmed.isEmpty {
            ContentUnavailableView(
                "Search your library",
                systemImage: "square.stack.fill",
                description: Text("Typo-tolerant offline search across your liked songs, playlists, albums, and downloads.")
            )
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        } else if offlineLibrarySongs.isEmpty && offlineLibraryPlaylists.isEmpty && offlineLibrarySaved.isEmpty {
            ContentUnavailableView(
                "No library matches",
                systemImage: "magnifyingglass",
                description: Text("No local songs, playlists, or saved albums matched “\(trimmed)”.")
            )
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        } else {
            if !offlineLibrarySongs.isEmpty {
                Section("Songs in Library") {
                    ForEach(offlineLibrarySongs.indexed) { entry in
                        let idx = entry.index
                        let song = entry.song
                        SongRow(song: song) {
                            recentSearches.record(.song(song))
                            player.play(offlineLibrarySongs, from: idx, source: .named(String(localized: "Your Library"), icon: "books.vertical.fill"))
                        }
                        .listRowBackground(Color.clear)
                    }
                }
            }
            if !offlineLibraryPlaylists.isEmpty {
                Section("Playlists") {
                    ForEach(offlineLibraryPlaylists) { playlist in
                        Button {
                            openRoute?(.playlist(id: playlist.id))
                        } label: {
                            HStack(spacing: AppSpacing.sm) {
                                PlaylistCover(playlist: playlist)
                                    .frame(width: 48, height: 48)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(playlist.name)
                                        .font(.body.weight(.medium))
                                        .foregroundStyle(AppTheme.primaryText)
                                        .lineLimit(2)
                                    Text(songCount(playlist.songs.count))
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.subtle)
                                }
                                Spacer()
                                Image(systemName: "chevron.forward")
                                    .foregroundStyle(AppTheme.subtle)
                            }
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Color.clear)
                    }
                }
            }
            if !offlineLibrarySaved.isEmpty {
                Section("Saved Albums & Playlists") {
                    ForEach(offlineLibrarySaved) { saved in
                        Button {
                            recentSearches.record(.saved(saved))
                            openRoute?(.of(browseId: saved.browseId, title: saved.title))
                        } label: {
                            HStack(spacing: AppSpacing.sm) {
                                Artwork(url: saved.thumbnailUrl)
                                    .frame(width: 48, height: 48)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(saved.title)
                                        .font(.body.weight(.medium))
                                        .foregroundStyle(AppTheme.primaryText)
                                        .lineLimit(2)
                                    Text(saved.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.subtle)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: "chevron.forward")
                                    .foregroundStyle(AppTheme.subtle)
                            }
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Color.clear)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ r: SearchResult) -> some View {
        switch r {
        case let .topTrack(song):
            Button {
                Haptics.selection()
                recentSearches.record(.song(song))
                player.play([song], source: .named(String(localized: "Search"), icon: "magnifyingglass"))
            } label: {
                HStack(spacing: AppSpacing.sm) {
                    Artwork(url: song.thumbnailUrl)
                        .frame(width: 50, height: 50)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title)
                            .font(.body.weight(.medium))
                            .foregroundStyle(AppTheme.primaryText)
                            .lineLimit(2)
                        HStack(spacing: 5) {
                            Text("Top result")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppTheme.textAccent)
                            SubtitleLine(text: song.artist, explicit: song.isExplicit == true, font: .caption)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(AppTheme.textAccent)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Top result: \(song.title) by \(song.artist)"))

        case let .track(song):
            SongRow(song: song) {
                recentSearches.record(.song(song))
                player.play([song], source: .named(String(localized: "Search"), icon: "magnifyingglass"))
            }

        case let .browse(item):
            Button {
                Haptics.selection()
                recentSearches.record(.browse(item))
                openRoute?(Route.of(browseId: item.browseId, title: item.title))
            } label: {
                HStack(spacing: AppSpacing.sm) {
                    Artwork(url: item.thumbnailUrl, circle: item.type == .artist)
                        .frame(width: 50, height: 50)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                            .font(.body.weight(.medium))
                            .foregroundStyle(AppTheme.primaryText)
                            .lineLimit(1)
                        SubtitleLine(text: item.subtitle, explicit: item.explicit)
                    }
                    Spacer()
                    Image(systemName: "chevron.forward")
                        .foregroundStyle(AppTheme.subtle)
                }
            }
            .buttonStyle(.plain)
        }
    }

    private func openShelfItem(_ item: ShelfItem) {
        if let browseId = item.browseId {
            openRoute?(.of(browseId: browseId, title: item.title))
        } else if let song = item.song {
            player.play([song], source: .named(String(localized: "Search"), icon: "magnifyingglass"))
        }
    }

    private static func key(_ query: String, _ scope: SearchScope) -> String {
        scope.rawValue + "\u{1F}" + query.lowercased()
    }

    private func consumePendingQuery() {
        guard let q = PendingSearchQuery.take() else { return }
        isSearchPresented = true
        query = q
        submit()
    }

    /// Presents the search field when RootView asked for it (Cmd-F, deep link,
    /// App Intent). The token is only honoured while this destination is the
    /// selected one, so a focus request can never pop the keyboard over
    /// another destination — it waits until Search becomes active.
    private func applyFocusTokenIfNeeded() {
        guard isActive, focusToken != lastSeenFocusToken else { return }
        lastSeenFocusToken = focusToken
        consumePendingQuery()
        isSearchPresented = true
    }

    private func submit() {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        suggestions = []
        if scope == .inLibrary {
            searched = q
            return
        }
        if resultsKey != Self.key(q, scope) || structuredError != nil {
            performSearch(q)
        }
    }

    private func cancelInFlightSearch() {
        searchTask?.cancel()
        searchTask = nil
        requestToken += 1
        kitSearchSuggestions = []
        searching = false
    }

    private func performSearch(_ q: String) {
        searchTask?.cancel()
        requestToken += 1
        let token = requestToken
        let requestScope = scope
        let key = Self.key(q, requestScope)
        kitSearchSuggestions = []
        searching = true
        structuredError = nil
        continuation = nil
        loadingMore = false
        loadMoreError = false

        searchTask = Task {
            let online = await NetworkMonitor.shared.isOnline
            guard !Task.isCancelled, token == requestToken else { return }
            isOnline = online
            guard online else {
                searched = q
                structuredError = .offline
                searching = false
                return
            }

            do {
                let fetched = try await Self.fetch(q, scope: requestScope)
                guard !Task.isCancelled, token == requestToken else { return }
                results = fetched.results
                continuation = fetched.continuation
                resultsKey = key
                searched = q
                structuredError = nil
                Task {
                    await loadKitSearchSuggestions(for: q, results: fetched.results, token: token, scope: requestScope)
                }
            } catch {
                guard !Task.isCancelled, token == requestToken else { return }
                if (error as? CancellationError) == nil {
                    structuredError = StructuredNetworkError.from(error)
                    searched = q
                }
            }
            if token == requestToken { searching = false }
        }
    }

    private func loadKitSearchSuggestions(for q: String, results: [SearchResult], token: Int, scope: SearchScope) async {
        guard scope != .inLibrary, UserMusicRecommendationManager.shared.isEnabled,
              await NetworkMonitor.shared.isOnline else { return }
        let searchSongs = MusicCatalogSearch.songs(from: results)
        let seed = searchSongs.first ?? resolvedLibraryMatches(for: q).songs.first
        guard let seed else { return }
        var excluded = Set(searchSongs.map(\.videoId))
        excluded.insert(seed.videoId)
        let recommendations = await UserMusicRecommendationManager.shared.searchSuggestions(
            seed: seed,
            excluding: excluded,
            limit: 6
        )
        guard token == requestToken, resultsKey == Self.key(q, scope) else { return }
        kitSearchSuggestions = recommendations.map(\.song)
    }

    private static func fetch(_ q: String, scope: SearchScope) async throws -> (results: [SearchResult], continuation: String?) {
        if let params = scope.innertubeParams {
            if let page = try? await MusicCatalogSearch.shared.page(q, params: params) {
                try Task.checkCancellation()
                if !page.results.isEmpty { return page }
            }
            try Task.checkCancellation()
        }
        return (try await MusicCatalogSearch.shared.results(q), nil)
    }

    private func loadMore() {
        guard let token = continuation, !loadingMore else { return }
        loadingMore = true
        let requestKey = resultsKey
        let requestToken = self.requestToken
        Task {
            defer { if requestToken == self.requestToken { loadingMore = false } }
            do {
                let page = try await MusicCatalogSearch.shared.more(token)
                guard requestToken == self.requestToken, requestKey == resultsKey else { return }
                let known = Set(results.map(\.id))
                results.append(contentsOf: page.results.filter { !known.contains($0.id) })
                continuation = page.results.isEmpty ? nil : page.continuation
                loadMoreError = false
            } catch {
                guard requestToken == self.requestToken, requestKey == resultsKey else { return }
                if error is CancellationError { return }
                loadMoreError = true
            }
        }
    }
}
