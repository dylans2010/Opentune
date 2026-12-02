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
    @State private var results: [SearchResult] = []
    @State private var suggestions: [String] = []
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
    @State private var intelligenceResult: LibraryQueryResult?
    @State private var runningIntelligence = false
    @State private var savedPlaylistBanner: String?
    @FocusState private var promptFocused: Bool
    @ObservedObject private var rediscover = RediscoverStore.shared
    @ObservedObject private var offlineMixes = OfflineMixStore.shared
    @ObservedObject private var userChoices = UserMusicChoicesCoordinator.shared
    @State private var selectedTrackSet: TrackCollectionSelection?
    @State private var mixListSheet: MixListSelection?

    private let quickPrompts = [
        "new for me",
        "late night vibes",
        "focus flow",
        "workout energy",
        "most played",
        "forgotten"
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

    private var matchingRecentSearches: [String] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        return library.searches.filter { $0.localizedCaseInsensitiveContains(q) && $0.caseInsensitiveCompare(q) != .orderedSame }.prefix(3).map { $0 }
    }

    var body: some View {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)

        VStack(spacing: 0) {
            if isSearchPresented || !trimmedQuery.isEmpty || !searched.isEmpty {
                scopeBar
            }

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
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.immediately)
            .bottomScrollClearance()
            .refreshable {
                await library.refreshPersonalizedDiscovery(force: true)
                await rediscover.refreshAndWait(force: true)
                await userChoices.refresh(library: library, force: true)
            }
        }
        .background(AppTheme.background)
        .sheet(isPresented: $showAskForMusic) {
            NavigationStack {
                ScrollView {
                    askSection
                        .padding(.vertical, AppSpacing.md)
                }
                .background(AppTheme.background)
                .navigationTitle("Ask for Music")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") {
                            showAskForMusic = false
                        }
                    }
                }
            }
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
        .navigationTitle("Search")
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
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    Haptics.selection()
                    showAskForMusic = true
                } label: {
                    Label("Ask for Music", systemImage: "apple.intelligence")
                }
                .accessibilityLabel("Ask for Music")
                .accessibilityIdentifier("search-ask-for-music")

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
    private var activeSearchRecentSearchesSection: some View {
        if library.searches.isEmpty {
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
            let recents = matchingRecentSearches
            let remote = Array(suggestions.filter { !recents.contains($0) }.prefix(max(0, 6 - recents.count)))
            if !recents.isEmpty || !remote.isEmpty {
                Section {
                    ForEach(recents, id: \.self) { text in
                        suggestionRow(text, systemImage: "clock.arrow.circlepath")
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
        discoverRow { askSection }
        discoverRow { radioEntry }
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

    private var radioEntry: some View {
        Button {
            Haptics.selection()
            openRoute?(.radio)
        } label: {
            HStack(spacing: AppSpacing.md) {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.title2)
                    .foregroundStyle(AppTheme.textAccent)
                    .frame(width: 44, height: 44)
                    .background(
                        AppTheme.accent.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous)
                    )
                VStack(alignment: .leading, spacing: 2) {
                    Text("Radio")
                        .font(.headline)
                        .foregroundStyle(AppTheme.primaryText)
                    Text("Live stations from around the world")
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
        .accessibilityLabel("Radio. Live stations from around the world.")
    }

    private func discoverRow<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
            .listRowInsets(EdgeInsets(top: AppSpacing.sm, leading: 0, bottom: AppSpacing.sm, trailing: 0))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }

    private var askSection: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            HStack(spacing: AppSpacing.sm) {
                IntelligenceSymbol(size: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Ask for Music")
                        .font(.headline)
                        .foregroundStyle(AppTheme.primaryText)
                        .accessibilityAddTraits(.isHeader)
                    Text("Describe a mood, an activity, or an artist")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                }
                Spacer(minLength: 0)
            }

            promptField

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: AppSpacing.xs) {
                    ForEach(quickPrompts, id: \.self) { prompt in
                        FilterChip(title: prompt.capitalized, isSelected: intelligenceQuery == prompt) {
                            intelligenceQuery = prompt
                            Task { await runIntelligenceSearch() }
                        }
                        .frame(minHeight: 44)
                    }
                }
            }
            .scrollClipDisabled()

            if let result = intelligenceResult {
                Divider()
                intelligenceResult(result)
                    .transition(.opacity)
            }

            if let savedPlaylistBanner {
                Label(savedPlaylistBanner, systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppTheme.success)
            }
        }
        .padding(AppSpacing.md)
        .clipShape(RoundedRectangle(cornerRadius: AppRadius.xl, style: .continuous))
        .intelligenceCard()
        .padding(.horizontal)
    }

    private var promptField: some View {
        HStack(spacing: AppSpacing.xs) {
            TextField("Try “chill indie” or “workout”", text: $intelligenceQuery)
                .textFieldStyle(.plain)
                .submitLabel(.search)
                .focused($promptFocused)
                .onSubmit {
                    Task { await runIntelligenceSearch() }
                }

            if runningIntelligence {
                ProgressView()
                    .controlSize(.small)
            } else if !intelligenceQuery.isEmpty {
                Button {
                    intelligenceQuery = ""
                    intelligenceResult = nil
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
        .frame(minHeight: 46)
        .background(Color.primary.opacity(0.06), in: Capsule())
    }

    private func intelligenceResult(_ result: LibraryQueryResult) -> some View {
        let primarySongs = result.recommendedSongs.isEmpty ? result.matchedSongs : result.recommendedSongs
        let defaultTitle = result.generatedPlaylists.first?.title ?? intelligenceQuery.capitalized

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
                                .background(Color.primary.opacity(0.08), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(AppTheme.primaryText)
                        .accessibilityLabel("Save as playlist")

                        Button {
                            Haptics.impact(.light)
                            player.play(primarySongs)
                        } label: {
                            Image(systemName: "play.fill")
                                .font(.body.weight(.bold))
                                .frame(width: 44, height: 44)
                                .background(AppTheme.accent, in: Circle())
                        }
                        .buttonStyle(.plain)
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
                            player.play(primarySongs, from: entry.index)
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

    private func runIntelligenceSearch() async {
        let prompt = intelligenceQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, !runningIntelligence else { return }
        promptFocused = false
        runningIntelligence = true
        savedPlaylistBanner = nil
        defer { runningIntelligence = false }

        let result = await LibraryIntelligence.searchWithIntelligence(prompt, in: library.intelligenceStore)
        withAnimation(.easeInOut(duration: 0.2)) { intelligenceResult = result }
    }

    private func saveResultAsPlaylist(_ result: LibraryQueryResult) {
        let songsToSave = result.recommendedSongs.isEmpty ? result.matchedSongs : result.recommendedSongs
        guard !songsToSave.isEmpty else { return }
        let trimmed = intelligenceQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = result.generatedPlaylists.first?.title ?? (trimmed.isEmpty ? "New Playlist" : trimmed.capitalized)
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
        if !library.searches.isEmpty {
            Section {
                ForEach(Array(library.searches.prefix(8)), id: \.self) { s in
                    Button {
                        Haptics.selection()
                        query = s
                        submit()
                    } label: {
                        Label(s, systemImage: "clock.arrow.circlepath")
                            .foregroundStyle(AppTheme.primaryText)
                    }
                    .swipeActions {
                        Button(role: .destructive) {
                            library.removeSearch(s)
                        } label: {
                            Label("Remove", systemImage: "xmark")
                        }
                    }
                }
            } header: {
                HStack {
                    Text("Recent searches")
                    Spacer()
                    Button("Clear") {
                        library.clearSearches()
                    }
                    .font(.caption)
                    .accessibilityLabel("Clear recent searches")
                }
            }
            .listRowBackground(Color.clear)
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
                            player.play(offlineLibrarySongs, from: idx)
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
                player.play([song])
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
                player.play([song])
            }

        case let .browse(item):
            Button {
                Haptics.selection()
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
            player.play([song])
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
        library.recordSearch(q)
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
        searching = false
    }

    private func performSearch(_ q: String) {
        searchTask?.cancel()
        requestToken += 1
        let token = requestToken
        let requestScope = scope
        let key = Self.key(q, requestScope)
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
