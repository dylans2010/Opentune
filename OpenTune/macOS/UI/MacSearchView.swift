import OpenTuneCore
import SwiftUI

struct MacSearchView: View {
    @EnvironmentObject private var library: MacLibrary
    @EnvironmentObject private var player: MacPlayer

    @Binding var query: String
    var submitCount: Int = 0
    var onSelectPlaylist: (String) -> Void = { _ in }

    @StateObject private var session = SearchKit.shared.makeSession()
    @ObservedObject private var history = SearchHistoryStore.shared
    @State private var selectedBrowseItem: BrowseItem?

    private let browseColumns = [
        GridItem(.adaptive(minimum: 165, maximum: 205), spacing: MacSpacing.md, alignment: .top)
    ]

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var historyEntries: [SearchHistoryEntry] {
        history.entries.filter { entry in
            if case let .entity(entity) = entry.content {
                return entity.kind != .radioStation
            }
            return true
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: MacSpacing.xl) {
                searchHeader

                if trimmedQuery.isEmpty {
                    recentSearches
                } else {
                    resultsContent(session.snapshot)
                }
            }
            .padding(.horizontal, MacSpacing.lg)
            .padding(.top, MacSpacing.lg)
            .padding(.bottom, 100)
        }
        .navigationTitle("Search")
        .onChange(of: query) { _, newValue in
            session.updateText(newValue)
        }
        .onChange(of: submitCount) { _, _ in
            session.submit(query)
        }
        .onAppear {
            session.activate()
            session.updateText(query)
            if session.snapshot.phase == .idle, !trimmedQuery.isEmpty {
                session.retry()
            }
        }
        .onDisappear {
            session.deactivate()
        }
        .sheet(item: $selectedBrowseItem) { item in
            MacBrowseDetailSheet(item: item)
                .frame(minWidth: 640, minHeight: 500)
        }
    }

    private var searchHeader: some View {
        VStack(alignment: .leading, spacing: MacSpacing.sm) {
            HStack {
                Text("Search")
                    .font(MacType.pageTitle)
                Spacer()
                if session.isSearching {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("Searching")
                }
            }

            HStack(spacing: MacSpacing.xs) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(MacTheme.subtle)

                TextField("Songs, albums, artists, playlists, lyrics", text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .onSubmit {
                        session.submit(query)
                    }
                    .onExitCommand {
                        session.dismissSuggestions()
                    }

                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(MacTheme.subtle)
                    }
                    .buttonStyle(.plain)
                    .help("Clear")
                    .accessibilityLabel("Clear Search")
                }
            }
            .padding(.horizontal, MacSpacing.md)
            .padding(.vertical, MacSpacing.sm)
            .macGlassCard(cornerRadius: MacRadius.md, interactive: true)

            if !trimmedQuery.isEmpty {
                if !session.suggestions.isEmpty {
                    suggestionList
                }

                Picker("Category", selection: categorySelection) {
                    ForEach(session.categories) { category in
                        Text(title(for: category)).tag(category)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
        }
    }

    private var categorySelection: Binding<SearchCategory> {
        Binding(
            get: { session.category },
            set: { session.select($0) }
        )
    }

    private var suggestionList: some View {
        VStack(spacing: 0) {
            ForEach(session.suggestions) { suggestion in
                Button {
                    runSearch(suggestion.text)
                } label: {
                    HStack(spacing: MacSpacing.xs) {
                        Image(systemName: suggestion.origin == .history ? "clock" : "magnifyingglass")
                            .font(.caption)
                            .foregroundStyle(MacTheme.subtle)
                            .frame(width: 18)
                        Text(suggestion.text)
                            .font(.subheadline)
                            .foregroundStyle(MacTheme.primaryText)
                            .lineLimit(1)
                        Spacer(minLength: MacSpacing.sm)
                    }
                    .padding(.horizontal, MacSpacing.sm)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, MacSpacing.xxs)
        .macGlassCard(cornerRadius: MacRadius.md)
    }

    @ViewBuilder
    private var recentSearches: some View {
        let entries = historyEntries
        if entries.isEmpty {
            ContentUnavailableView(
                "Search the Catalog",
                systemImage: "magnifyingglass",
                description: Text("Find songs, albums, artists, playlists, and lyrics to play or add to your library.")
            )
            .frame(maxWidth: .infinity, minHeight: 260)
        } else {
            VStack(alignment: .leading, spacing: MacSpacing.sm) {
                HStack {
                    Text("Recent Searches")
                        .font(MacType.sectionHeading)
                    Spacer()
                    Button("Clear") {
                        SearchKit.shared.clearHistory()
                    }
                    .buttonStyle(.plain)
                    .font(.subheadline)
                    .foregroundStyle(MacTheme.textAccent)
                }

                VStack(spacing: 2) {
                    ForEach(entries) { entry in
                        MacSearchHistoryRow(
                            entry: entry,
                            detail: detail(for: entry),
                            onOpen: { open(entry) },
                            onRemove: { history.remove(entry) }
                        )
                    }
                }
                .padding(MacSpacing.xs)
                .macGlassCard(cornerRadius: MacRadius.md)
            }
        }
    }

    @ViewBuilder
    private func resultsContent(_ snapshot: SearchResultsSnapshot) -> some View {
        if snapshot.isEmpty {
            if snapshot.phase == .complete {
                emptyResults(snapshot)
            }
        } else {
            if let suggestion = snapshot.spellingSuggestion {
                spellingSuggestionButton(suggestion)
            }

            if snapshot.category == .all, let top = snapshot.topResult {
                VStack(alignment: .leading, spacing: MacSpacing.sm) {
                    Text("Top Result")
                        .font(MacType.sectionHeading)

                    topResultCard(top.entity)
                }
            }

            ForEach(snapshot.sections) { section in
                if !section.results.isEmpty {
                    sectionView(section, in: snapshot)
                }
            }

            if snapshot.category != .all {
                loadMoreFooter(snapshot)
            }

            if snapshot.phase == .complete, !snapshot.failedSources.isEmpty {
                retryRow
            }
        }

        if snapshot.isOffline {
            Label("You’re offline. Showing results available on this Mac.", systemImage: "wifi.slash")
                .font(.footnote)
                .foregroundStyle(MacTheme.subtle)
        }
    }

    @ViewBuilder
    private func emptyResults(_ snapshot: SearchResultsSnapshot) -> some View {
        if snapshot.failedSources.isEmpty {
            ContentUnavailableView {
                Label("No Results for “\(snapshot.queryText)”", systemImage: "magnifyingglass")
            } description: {
                Text("Check the spelling or try a different search.")
            } actions: {
                if let suggestion = snapshot.spellingSuggestion {
                    spellingSuggestionButton(suggestion)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 220)
        } else {
            ContentUnavailableView {
                Label("Search Failed", systemImage: "exclamationmark.triangle")
            } description: {
                Text(snapshot.isOffline ? "Connect to the internet to search the catalog." : "The catalog couldn’t be reached.")
            } actions: {
                Button("Try Again") {
                    session.retry()
                }
                .buttonStyle(MacGlassButtonStyle(prominent: true))
            }
            .frame(maxWidth: .infinity, minHeight: 220)
        }
    }

    private func spellingSuggestionButton(_ suggestion: String) -> some View {
        Button {
            runSearch(suggestion)
        } label: {
            Text("Did you mean “\(suggestion)”?")
                .font(.subheadline)
                .foregroundStyle(MacTheme.textAccent)
        }
        .buttonStyle(.plain)
    }

    private var retryRow: some View {
        HStack(spacing: MacSpacing.xs) {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(MacTheme.subtle)
            Text("Some results couldn’t be loaded.")
                .font(.subheadline)
                .foregroundStyle(MacTheme.subtle)
            Spacer(minLength: MacSpacing.sm)
            Button("Try Again") {
                session.retry()
            }
            .buttonStyle(MacGlassButtonStyle())
        }
        .padding(.horizontal, MacSpacing.md)
        .padding(.vertical, MacSpacing.xs)
        .macGlassCard(cornerRadius: MacRadius.md)
    }

    @ViewBuilder
    private func loadMoreFooter(_ snapshot: SearchResultsSnapshot) -> some View {
        if session.isLoadingMore {
            HStack(spacing: MacSpacing.xs) {
                ProgressView()
                    .controlSize(.small)
                Text("Loading more…")
                    .font(.subheadline)
                    .foregroundStyle(MacTheme.subtle)
            }
            .frame(maxWidth: .infinity)
        } else if session.loadMoreFailed {
            HStack(spacing: MacSpacing.sm) {
                Text("Couldn’t load more results.")
                    .font(.subheadline)
                    .foregroundStyle(MacTheme.subtle)
                Button("Try Again") {
                    session.loadMore()
                }
                .buttonStyle(MacGlassButtonStyle())
            }
            .frame(maxWidth: .infinity)
        } else if snapshot.canLoadMore, snapshot.phase == .complete {
            Button("Load More") {
                session.loadMore()
            }
            .buttonStyle(MacGlassButtonStyle())
            .frame(maxWidth: .infinity)
            .id(snapshot.sections.reduce(0) { $0 + $1.results.count })
            .onAppear {
                session.loadMore()
            }
        }
    }

    private func sectionView(_ section: SearchSection, in snapshot: SearchResultsSnapshot) -> some View {
        let isPreview = snapshot.category == .all
        let results = isPreview
            ? Array(section.results.prefix(SearchKit.shared.configuration.sectionPreviewLimit))
            : section.results
        let seeAllCategory = category(for: section.kind)

        return VStack(alignment: .leading, spacing: MacSpacing.sm) {
            HStack {
                Text(title(for: section.kind))
                    .font(MacType.sectionHeading)
                Spacer()
                if isPreview {
                    if session.categories.contains(seeAllCategory) {
                        Button("See All") {
                            session.select(seeAllCategory)
                        }
                        .buttonStyle(.plain)
                        .font(.subheadline)
                        .foregroundStyle(MacTheme.textAccent)
                    }
                } else if section.kind == .songs {
                    Button {
                        player.playAll(section.results.compactMap(\.entity.song))
                    } label: {
                        Label("Play All", systemImage: "play.fill")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(MacGlassButtonStyle())
                }
            }

            switch section.kind {
            case .songs, .lyrics:
                songList(results, queue: section.results, showsLyricSnippet: section.kind == .lyrics)
            case .artists, .albums, .playlists, .radio, .metadata:
                entityGrid(results)
            }
        }
    }

    private func songList(
        _ results: [SearchRankedResult],
        queue: [SearchRankedResult],
        showsLyricSnippet: Bool
    ) -> some View {
        LazyVStack(spacing: 2) {
            ForEach(Array(results.enumerated()), id: \.element.id) { index, result in
                if let song = result.entity.song {
                    MacSongRow(
                        song: song,
                        index: index,
                        subtitleOverride: showsLyricSnippet ? lyricSubtitle(for: result) : nil,
                        onPlay: {
                            play(song, from: result.entity, in: queue)
                        }
                    )
                }
            }
        }
        .padding(MacSpacing.xs)
        .macGlassCard(cornerRadius: MacRadius.md)
    }

    private func entityGrid(_ results: [SearchRankedResult]) -> some View {
        LazyVGrid(columns: browseColumns, alignment: .leading, spacing: MacSpacing.md) {
            ForEach(results) { result in
                entityCard(result.entity)
            }
        }
    }

    private func entityCard(_ entity: SearchEntity) -> some View {
        let metadata = detail(for: entity)
        return Button {
            open(entity)
        } label: {
            VStack(alignment: .leading, spacing: MacSpacing.xs) {
                MacArtworkImage(
                    url: entity.artworkURL,
                    size: 165,
                    cornerRadius: entity.kind == .artist ? 82.5 : MacRadius.md
                )
                .frame(maxWidth: .infinity)

                Text(entity.title)
                    .font(MacType.songTitle)
                    .foregroundStyle(MacTheme.primaryText)
                    .lineLimit(1)

                Text(metadata.isEmpty ? typeName(for: entity) : metadata)
                    .font(MacType.artist)
                    .foregroundStyle(MacTheme.subtle)
                    .lineLimit(1)
            }
            .padding(MacSpacing.sm)
            .macGlassCard(cornerRadius: MacRadius.md, interactive: true)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            entityContextMenu(entity)
        }
    }

    @ViewBuilder
    private func entityContextMenu(_ entity: SearchEntity) -> some View {
        Button {
            open(entity)
        } label: {
            Label("Open", systemImage: "arrow.up.forward.square")
        }

        if let reference = entity.localPlaylist,
           let playlist = library.playlists.first(where: { $0.id == reference.id }),
           !playlist.songs.isEmpty {
            Button {
                session.recordSelection(entity)
                player.playAll(playlist.songs)
            } label: {
                Label("Play", systemImage: "play.fill")
            }
        }
    }

    private func topResultCard(_ entity: SearchEntity) -> some View {
        let metadata = detail(for: entity)
        return HStack(spacing: MacSpacing.md) {
            MacArtworkImage(
                url: entity.artworkURL,
                size: 84,
                cornerRadius: entity.kind == .artist ? 42 : MacRadius.md
            )

            VStack(alignment: .leading, spacing: 4) {
                Text(typeName(for: entity).uppercased())
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(MacTheme.textAccent)
                Text(entity.title)
                    .font(.title2.weight(.bold))
                    .lineLimit(1)
                if !metadata.isEmpty {
                    Text(metadata)
                        .font(.subheadline)
                        .foregroundStyle(MacTheme.subtle)
                        .lineLimit(1)
                }
            }

            Spacer()

            if let song = entity.song {
                HStack(spacing: MacSpacing.xs) {
                    Button {
                        open(entity)
                    } label: {
                        Label("Play", systemImage: "play.fill")
                    }
                    .buttonStyle(MacGlassButtonStyle(prominent: true))

                    Button {
                        library.toggleLike(song)
                    } label: {
                        Image(systemName: library.isLiked(song) ? "heart.fill" : "heart")
                            .foregroundStyle(library.isLiked(song) ? MacTheme.accent : MacTheme.primaryText)
                    }
                    .buttonStyle(MacGlassButtonStyle())
                    .help(library.isLiked(song) ? "Unlike" : "Like")
                }
            } else {
                Button("Open") {
                    open(entity)
                }
                .buttonStyle(MacGlassButtonStyle(prominent: true))
            }
        }
        .padding(MacSpacing.md)
        .macGlassCard(cornerRadius: MacRadius.lg, interactive: true)
        .contentShape(Rectangle())
        .onTapGesture {
            open(entity)
        }
        .contextMenu {
            if entity.song == nil {
                entityContextMenu(entity)
            }
        }
    }

    private func runSearch(_ text: String) {
        session.submit(text)
        query = text
    }

    private func open(_ entry: SearchHistoryEntry) {
        switch entry.content {
        case let .query(text):
            runSearch(text)
        case let .entity(entity):
            open(entity)
        }
    }

    private func open(_ entity: SearchEntity) {
        switch entity.payload {
        case let .song(song):
            player.play(song)
        case let .browse(item):
            var resolved = item
            if resolved.type == .other {
                switch entity.kind {
                case .artist: resolved.type = .artist
                case .album: resolved.type = .album
                case .song, .playlist, .radioStation, .musicMetadata: resolved.type = .playlist
                }
            }
            selectedBrowseItem = resolved
        case let .localPlaylist(reference):
            onSelectPlaylist(reference.id)
        case .radio, .musicBrainz:
            return
        }
        session.recordSelection(entity)
    }

    private func play(_ song: Song, from entity: SearchEntity, in queue: [SearchRankedResult]) {
        session.recordSelection(entity)
        let songs = queue.compactMap(\.entity.song)
        if let index = songs.firstIndex(where: { $0.videoId == song.videoId }) {
            player.playAll(songs, startingAt: index)
        } else {
            player.play(song)
        }
    }

    private func lyricSubtitle(for result: SearchRankedResult) -> String? {
        guard let snippet = result.candidate.lyricSnippet, !snippet.isEmpty else { return nil }
        return "\(result.entity.artistName) • “\(snippet)”"
    }

    private func detail(for entry: SearchHistoryEntry) -> String {
        guard case let .entity(entity) = entry.content else { return "" }
        let metadata = detail(for: entity)
        return metadata.isEmpty ? typeName(for: entity) : "\(typeName(for: entity)) • \(metadata)"
    }

    private func detail(for entity: SearchEntity) -> String {
        switch entity.payload {
        case .song:
            var parts = [entity.artistName]
            if let album = entity.albumName { parts.append(album) }
            if let year = entity.releaseYear { parts.append(String(year)) }
            return parts.filter { !$0.isEmpty }.joined(separator: " • ")
        case let .localPlaylist(reference):
            return reference.songCount == 1 ? "1 song" : "\(reference.songCount) songs"
        case .browse, .radio, .musicBrainz:
            return entity.subtitle.isEmpty && entity.kind != .artist ? entity.artistName : entity.subtitle
        }
    }

    private func typeName(for entity: SearchEntity) -> String {
        switch entity.kind {
        case .song: return "Song"
        case .artist: return "Artist"
        case .album: return "Album"
        case .playlist: return "Playlist"
        case .radioStation: return "Radio Station"
        case .musicMetadata: return "Music Metadata"
        }
    }

    private func title(for category: SearchCategory) -> String {
        switch category {
        case .all: return "All"
        case .songs: return "Songs"
        case .artists: return "Artists"
        case .albums: return "Albums"
        case .playlists: return "Playlists"
        case .radio: return "Radio"
        case .lyrics: return "Lyrics"
        }
    }

    private func title(for kind: SearchSectionKind) -> String {
        if kind == .metadata { return "Music Metadata" }
        return title(for: category(for: kind))
    }

    private func category(for kind: SearchSectionKind) -> SearchCategory {
        switch kind {
        case .songs: return .songs
        case .artists: return .artists
        case .albums: return .albums
        case .playlists: return .playlists
        case .radio: return .radio
        case .lyrics: return .lyrics
        case .metadata: return .all
        }
    }
}

private struct MacSearchHistoryRow: View {
    let entry: SearchHistoryEntry
    let detail: String
    let onOpen: () -> Void
    let onRemove: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: MacSpacing.sm) {
            switch entry.content {
            case .query:
                Image(systemName: "clock")
                    .foregroundStyle(MacTheme.subtle)
                    .frame(width: 36, height: 36)
            case let .entity(entity):
                MacArtworkImage(
                    url: entity.artworkURL,
                    size: 36,
                    cornerRadius: entity.kind == .artist ? 18 : MacRadius.xs
                )
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title)
                    .font(MacType.songTitle)
                    .foregroundStyle(MacTheme.primaryText)
                    .lineLimit(1)
                if !detail.isEmpty {
                    Text(detail)
                        .font(MacType.artist)
                        .foregroundStyle(MacTheme.subtle)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: MacSpacing.sm)

            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(MacTheme.subtle)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(isHovered ? 1 : 0)
            .help("Remove from Recent Searches")
            .accessibilityLabel("Remove from Recent Searches")
        }
        .padding(.horizontal, MacSpacing.sm)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: MacRadius.sm, style: .continuous)
                .fill(isHovered ? MacTheme.elevatedSurface.opacity(0.75) : Color.clear)
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovered = hovering
        }
        .onTapGesture(perform: onOpen)
        .accessibilityAddTraits(.isButton)
        .contextMenu {
            Button(role: .destructive, action: onRemove) {
                Label("Remove from Recent Searches", systemImage: "trash")
            }
        }
    }
}

private struct MacBrowseDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var player: MacPlayer

    let item: BrowseItem

    @State private var songs: [Song] = []
    @State private var subtitle: String = ""
    @State private var isLoading = true
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: MacSpacing.md) {
                MacArtworkImage(url: item.thumbnailUrl, size: 92, cornerRadius: item.type == .artist ? 46 : MacRadius.md)

                VStack(alignment: .leading, spacing: 4) {
                    Text(item.type.rawValue.capitalized)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(MacTheme.textAccent)
                    Text(item.title)
                        .font(.title2.weight(.bold))
                        .lineLimit(2)
                    Text(subtitle.isEmpty ? item.subtitle : subtitle)
                        .font(.subheadline)
                        .foregroundStyle(MacTheme.subtle)
                        .lineLimit(2)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: MacSpacing.xs) {
                    Button("Close") { dismiss() }
                        .buttonStyle(.plain)
                        .foregroundStyle(MacTheme.subtle)

                    if !songs.isEmpty {
                        Button {
                            player.playAll(songs)
                        } label: {
                            Label("Play All", systemImage: "play.fill")
                        }
                        .buttonStyle(MacGlassButtonStyle(prominent: true))
                    }
                }
            }
            .padding(MacSpacing.lg)

            Divider()

            if isLoading {
                ProgressView("Loading tracks…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage {
                ContentUnavailableView("Couldn't Load", systemImage: "exclamationmark.triangle", description: Text(errorMessage))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if songs.isEmpty {
                ContentUnavailableView("No Tracks Found", systemImage: "music.note")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(songs.enumerated()), id: \.offset) { idx, song in
                            MacSongRow(song: song, index: idx) {
                                player.playAll(songs, startingAt: idx)
                            }
                        }
                    }
                    .padding(MacSpacing.md)
                }
            }
        }
        .task(id: item.browseId) {
            isLoading = true
            errorMessage = nil
            do {
                if item.type == .artist {
                    let page = try await MusicRepository.artist(item.browseId)
                    songs = page.songs
                    subtitle = page.subscriberCountText ?? item.subtitle
                } else {
                    let page = try await MusicRepository.collection(item.browseId)
                    songs = page.songs
                    subtitle = page.subtitle
                }
            } catch {
                errorMessage = error.localizedDescription
            }
            isLoading = false
        }
    }
}
