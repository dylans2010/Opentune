import OpenTuneCore
import SwiftUI

struct MacSearchView: View {
    @EnvironmentObject private var library: MacLibrary
    @EnvironmentObject private var player: MacPlayer

    @Binding var query: String

    @State private var results: [SearchResult] = []
    @State private var isSearching = false
    @State private var errorMessage: String?
    @State private var searchTask: Task<Void, Never>?
    @State private var selectedBrowseItem: BrowseItem?

    private let browseColumns = [
        GridItem(.adaptive(minimum: 165, maximum: 205), spacing: MacSpacing.md)
    ]

    private var topResult: SearchResult? {
        results.first
    }

    private var songs: [Song] {
        MusicCatalogSearch.songs(from: results)
    }

    private var albums: [BrowseItem] {
        results.compactMap {
            if case let .browse(item) = $0, item.type == .album { return item }
            return nil
        }
    }

    private var playlists: [BrowseItem] {
        results.compactMap {
            if case let .browse(item) = $0, item.type == .playlist { return item }
            return nil
        }
    }

    private var artists: [BrowseItem] {
        results.compactMap {
            if case let .browse(item) = $0, item.type == .artist { return item }
            return nil
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MacSpacing.xl) {
                searchHeader

                if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    emptyQueryState
                } else if isSearching && results.isEmpty {
                    ProgressView("Searching…")
                        .frame(maxWidth: .infinity, minHeight: 220)
                } else if let errorMessage, results.isEmpty {
                    ContentUnavailableView {
                        Label("Search Failed", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(errorMessage)
                    } actions: {
                        Button("Try Again") {
                            triggerSearch(query, immediate: true)
                        }
                        .buttonStyle(MacGlassButtonStyle(prominent: true))
                    }
                    .frame(maxWidth: .infinity, minHeight: 220)
                } else if results.isEmpty {
                    ContentUnavailableView("No Results", systemImage: "magnifyingglass", description: Text("Try another song, artist, or album."))
                        .frame(maxWidth: .infinity, minHeight: 220)
                } else {
                    categorizedResults
                }
            }
            .padding(.horizontal, MacSpacing.lg)
            .padding(.top, MacSpacing.lg)
            .padding(.bottom, 100)
        }
        .navigationTitle("Search")
        .onChange(of: query) { _, newValue in
            triggerSearch(newValue, immediate: false)
        }
        .onAppear {
            if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && results.isEmpty {
                triggerSearch(query, immediate: true)
            }
        }
        .sheet(item: $selectedBrowseItem) { item in
            MacBrowseDetailSheet(item: item)
                .frame(minWidth: 640, minHeight: 500)
        }
    }

    // MARK: - Header

    private var searchHeader: some View {
        VStack(alignment: .leading, spacing: MacSpacing.sm) {
            HStack {
                Text("Search")
                    .font(MacType.pageTitle)
                Spacer()
                if isSearching {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            HStack(spacing: MacSpacing.xs) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(MacTheme.subtle)

                TextField("Songs, albums, artists, playlists", text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .onSubmit {
                        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            library.recordSearch(trimmed)
                            triggerSearch(trimmed, immediate: true)
                        }
                    }

                if !query.isEmpty {
                    Button {
                        query = ""
                        results = []
                        errorMessage = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(MacTheme.subtle)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, MacSpacing.md)
            .padding(.vertical, MacSpacing.sm)
            .macGlassCard(cornerRadius: MacRadius.md, interactive: true)
        }
    }

    // MARK: - Empty Query State (Recent Searches)

    private var emptyQueryState: some View {
        VStack(alignment: .leading, spacing: MacSpacing.md) {
            if !library.searches.isEmpty {
                HStack {
                    Text("Recent Searches")
                        .font(MacType.sectionHeading)
                    Spacer()
                    Button("Clear") {
                        library.clearSearches()
                    }
                    .buttonStyle(.plain)
                    .font(.subheadline)
                    .foregroundStyle(MacTheme.textAccent)
                }

                MacFlowLayout(spacing: MacSpacing.xs) {
                    ForEach(library.searches, id: \.self) { term in
                        Button {
                            query = term
                            triggerSearch(term, immediate: true)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "clock")
                                    .font(.caption)
                                    .foregroundStyle(MacTheme.subtle)
                                Text(term)
                                    .font(.subheadline)
                            }
                            .padding(.horizontal, MacSpacing.sm)
                            .padding(.vertical, 6)
                            .macGlassCapsule(interactive: true)
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else {
                ContentUnavailableView(
                    "Search the Catalog",
                    systemImage: "magnifyingglass",
                    description: Text("Find songs, albums, artists, and playlists to play or add to your library.")
                )
                .frame(maxWidth: .infinity, minHeight: 260)
            }
        }
    }

    // MARK: - Categorized Results

    @ViewBuilder
    private var categorizedResults: some View {
        if let topResult {
            VStack(alignment: .leading, spacing: MacSpacing.sm) {
                Text("Top Result")
                    .font(MacType.sectionHeading)

                topResultCard(topResult)
            }
        }

        if !songs.isEmpty {
            VStack(alignment: .leading, spacing: MacSpacing.sm) {
                HStack {
                    Text("Songs")
                        .font(MacType.sectionHeading)
                    Spacer()
                    Button {
                        player.playAll(songs)
                    } label: {
                        Label("Play All", systemImage: "play.fill")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(MacGlassButtonStyle())
                }

                VStack(spacing: 2) {
                    ForEach(Array(songs.prefix(12).enumerated()), id: \.offset) { idx, song in
                        MacSongRow(song: song, index: idx) {
                            player.playAll(songs, startingAt: idx)
                        }
                    }
                }
                .padding(MacSpacing.xs)
                .macGlassCard(cornerRadius: MacRadius.md)
            }
        }

        if !albums.isEmpty {
            browseGridSection(title: "Albums", items: albums)
        }

        if !artists.isEmpty {
            browseGridSection(title: "Artists", items: artists)
        }

        if !playlists.isEmpty {
            browseGridSection(title: "Playlists", items: playlists)
        }
    }

    @ViewBuilder
    private func topResultCard(_ result: SearchResult) -> some View {
        switch result {
        case let .topTrack(song), let .track(song):
            HStack(spacing: MacSpacing.md) {
                MacArtworkImage(url: song.thumbnailUrl, size: 84, cornerRadius: MacRadius.md)

                VStack(alignment: .leading, spacing: 4) {
                    Text("TOP TRACK")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(MacTheme.textAccent)
                    Text(song.title)
                        .font(.title2.weight(.bold))
                        .lineLimit(1)
                    Text(song.artist)
                        .font(.subheadline)
                        .foregroundStyle(MacTheme.subtle)
                        .lineLimit(1)
                }

                Spacer()

                HStack(spacing: MacSpacing.xs) {
                    Button {
                        player.play(song)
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
                }
            }
            .padding(MacSpacing.md)
            .macGlassCard(cornerRadius: MacRadius.lg, interactive: true)

        case let .browse(item):
            HStack(spacing: MacSpacing.md) {
                MacArtworkImage(url: item.thumbnailUrl, size: 84, cornerRadius: item.type == .artist ? 42 : MacRadius.md)

                VStack(alignment: .leading, spacing: 4) {
                    Text(item.type.rawValue.uppercased())
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(MacTheme.textAccent)
                    Text(item.title)
                        .font(.title2.weight(.bold))
                        .lineLimit(1)
                    if !item.subtitle.isEmpty {
                        Text(item.subtitle)
                            .font(.subheadline)
                            .foregroundStyle(MacTheme.subtle)
                            .lineLimit(1)
                    }
                }

                Spacer()

                Button("Open") {
                    selectedBrowseItem = item
                }
                .buttonStyle(MacGlassButtonStyle(prominent: true))
            }
            .padding(MacSpacing.md)
            .macGlassCard(cornerRadius: MacRadius.lg, interactive: true)
            .onTapGesture {
                selectedBrowseItem = item
            }
        }
    }

    private func browseGridSection(title: String, items: [BrowseItem]) -> some View {
        VStack(alignment: .leading, spacing: MacSpacing.sm) {
            Text(title)
                .font(MacType.sectionHeading)

            LazyVGrid(columns: browseColumns, spacing: MacSpacing.md) {
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: MacSpacing.xs) {
                        MacArtworkImage(
                            url: item.thumbnailUrl,
                            size: 165,
                            cornerRadius: item.type == .artist ? 82.5 : MacRadius.md
                        )
                        .frame(maxWidth: .infinity)

                        Text(item.title)
                            .font(MacType.songTitle)
                            .lineLimit(1)

                        Text(item.subtitle)
                            .font(MacType.artist)
                            .foregroundStyle(MacTheme.subtle)
                            .lineLimit(1)
                    }
                    .padding(MacSpacing.sm)
                    .macGlassCard(cornerRadius: MacRadius.md, interactive: true)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        selectedBrowseItem = item
                    }
                }
            }
        }
    }

    // MARK: - Search Execution

    private func triggerSearch(_ raw: String, immediate: Bool) {
        searchTask?.cancel()
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            results = []
            isSearching = false
            errorMessage = nil
            return
        }

        searchTask = Task {
            if !immediate {
                try? await Task.sleep(for: .milliseconds(300))
            }
            guard !Task.isCancelled else { return }

            isSearching = true
            errorMessage = nil

            do {
                let fetched = try await MusicCatalogSearch.shared.results(trimmed)
                guard !Task.isCancelled else { return }
                results = fetched
                isSearching = false
                if immediate {
                    library.recordSearch(trimmed)
                }
            } catch {
                guard !Task.isCancelled else { return }
                errorMessage = error.localizedDescription
                isSearching = false
            }
        }
    }
}

// MARK: - Browse Detail Sheet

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

// MARK: - Flow Layout for Chips

private struct MacFlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += lineHeight + spacing
                lineHeight = 0
            }
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(width: proposal.width ?? x, height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += lineHeight + spacing
                lineHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}
