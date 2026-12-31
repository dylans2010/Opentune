import OpenTuneCore
import SwiftUI

struct SearchResultsContent: View, Equatable {
    @ObservedObject private var cleanMusic = CleanMusicEngine.shared
    @PlayerHandle private var player
    let snapshot: SearchResultsSnapshot
    let suggestions: [SearchSuggestion]
    let isLoadingMore: Bool
    let loadMoreFailed: Bool
    let previewLimit: Int
    let query: String
    let session: SearchSession
    let isScrolledAway: Binding<Bool>
    let runSearch: (String) -> Void

    nonisolated static func == (lhs: SearchResultsContent, rhs: SearchResultsContent) -> Bool {
        lhs.snapshot == rhs.snapshot
            && lhs.suggestions == rhs.suggestions
            && lhs.isLoadingMore == rhs.isLoadingMore
            && lhs.loadMoreFailed == rhs.loadMoreFailed
            && lhs.previewLimit == rhs.previewLimit
            && lhs.query == rhs.query
    }

    private var isSearching: Bool {
        snapshot.phase == .searching || snapshot.phase == .partial
    }

    private var isComplete: Bool {
        snapshot.phase == .complete
    }

    private var visibleSections: [SearchSection] {
        snapshot.sections.filter { !$0.results.isEmpty }
    }

    private var spellingSuggestion: String? {
        guard let suggestion = snapshot.spellingSuggestion?.trimmingCharacters(in: .whitespacesAndNewlines),
              !suggestion.isEmpty,
              suggestion.caseInsensitiveCompare(snapshot.queryText) != .orderedSame else { return nil }
        return suggestion
    }

    var body: some View {
        List {
            suggestionsSection
            statusRows
            if isComplete, snapshot.isEmpty {
                emptyResults
            } else {
                results
            }
        }
        .searchListChrome(isScrolledAway: isScrolledAway)
        .overlay(alignment: .top) {
            SearchActivityIndicator(isSearching: isSearching)
        }
        .onAppear { prewarmTopResults() }
        .onChange(of: snapshot) { _, _ in prewarmTopResults() }
    }

    private func prewarmTopResults() {
        var songs: [Song] = []
        if let topSong = snapshot.topResult?.entity.song {
            songs.append(topSong)
        }
        for section in snapshot.sections where section.kind == .songs || section.kind == .lyrics {
            for result in section.results.prefix(6) {
                guard let song = result.entity.song else { continue }
                if !songs.contains(where: { $0.videoId == song.videoId }) { songs.append(song) }
                if songs.count >= 5 { break }
            }
            if songs.count >= 5 { break }
        }
        player.prewarmSearchResults(songs)
        var artworkRequests: [SearchITunesArtworkRequest] = []
        if let topEntity = snapshot.topResult?.entity, let request = topEntity.itunesArtworkRequest {
            artworkRequests.append(request)
        }
        for section in snapshot.sections.prefix(6) {
            for result in section.results.prefix(8) {
                if let request = result.entity.itunesArtworkRequest {
                    artworkRequests.append(request)
                }
            }
        }
        if !artworkRequests.isEmpty {
            Task(priority: .utility) {
                await SearchITunesArtworkStore.shared.prewarm(artworkRequests)
            }
        }
    }

    @ViewBuilder
    private var suggestionsSection: some View {
        if !suggestions.isEmpty {
            Section {
                ForEach(suggestions) { suggestion in
                    SearchSuggestionRow(
                        suggestion: suggestion,
                        typed: snapshot.queryText,
                        session: session,
                        runSearch: runSearch
                    )
                    .equatable()
                    .listRowBackground(Color.clear)
                }
            }
        }
    }

    @ViewBuilder
    private var statusRows: some View {
        if snapshot.isOffline {
            Label("You're offline — showing matches from your library and downloads.", systemImage: "wifi.slash")
                .font(.footnote.weight(.medium))
                .foregroundStyle(AppTheme.subtle)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        }
        if isComplete, !snapshot.failedSources.isEmpty {
            HStack(spacing: AppSpacing.sm) {
                Label("Some results couldn't be loaded", systemImage: "exclamationmark.triangle")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(AppTheme.subtle)
                Spacer(minLength: 0)
                Button("Retry") {
                    Haptics.selection()
                    session.retry()
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(AppTheme.textAccent)
                .buttonStyle(.borderless)
                .accessibilityLabel("Retry search")
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
        if !snapshot.activeFilters.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: AppSpacing.xs) {
                    Image(systemName: "line.3.horizontal.decrease")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.subtle)
                        .accessibilityHidden(true)
                    ForEach(snapshot.activeFilters, id: \.self) { filter in
                        Text(filter)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.textAccent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .liquidGlass(in: Capsule(), tint: AppTheme.accent.opacity(0.16))
                    }
                }
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Filters: \(snapshot.activeFilters.joined(separator: ", "))")
        }
        if let spellingSuggestion {
            Button {
                Haptics.selection()
                runSearch(spellingSuggestion)
            } label: {
                HStack(spacing: AppSpacing.sm) {
                    Image(systemName: "text.magnifyingglass")
                        .foregroundStyle(AppTheme.subtle)
                        .accessibilityHidden(true)
                    Text("Did you mean “\(spellingSuggestion)”?")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(AppTheme.textAccent)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
    }

    private var emptyResults: some View {
        ContentUnavailableView(
            "No results for “\(snapshot.queryText)”",
            systemImage: snapshot.category == .lyrics ? "quote.bubble" : "magnifyingglass",
            description: Text(emptyDescription)
        )
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    private var emptyDescription: String {
        if snapshot.category == .lyrics {
            return String(localized: "Lyrics search covers songs whose lyrics you have opened or saved. Play a song and open its lyrics to make them searchable.")
        }
        if snapshot.isOffline {
            return String(localized: "Nothing in your library or downloads matches. Connect to the internet to search the full catalogue.")
        }
        if snapshot.category == .all {
            return String(localized: "Check the spelling or try different words.")
        }
        return String(localized: "Check the spelling or try another category.")
    }

    @ViewBuilder
    private var results: some View {
        let sections = visibleSections
        if snapshot.category == .all {
            if let top = snapshot.topResult {
                SearchTopResultCard(entity: top.entity, session: session)
                    .equatable()
                    .listRowInsets(EdgeInsets(top: AppSpacing.xs, leading: AppSpacing.md, bottom: AppSpacing.xs, trailing: AppSpacing.md))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            ForEach(sections) { section in
                Section {
                    rows(for: section, limit: section.kind == .songs ? previewLimit + 2 : previewLimit)
                } header: {
                    SearchSectionHeader(
                        title: section.kind.title,
                        seeAll: section.kind.category.flatMap { category in
                            session.categories.contains(category) ? { session.select(category) } : nil
                        }
                    )
                }
            }
        } else {
            ForEach(sections) { section in
                if sections.count > 1 {
                    Section {
                        rows(for: section, limit: nil)
                    } header: {
                        SearchSectionHeader(title: section.kind.title, seeAll: nil)
                    }
                } else {
                    rows(for: section, limit: nil)
                }
            }
            if snapshot.canLoadMore, isComplete {
                loadMoreFooter
            }
        }
    }

    private func rows(for section: SearchSection, limit: Int?) -> some View {
        let visible = limit.map { Array(section.results.prefix(max($0, 0))) } ?? section.results
        let showsSnippet = section.kind == .lyrics
        return ForEach(visible) { result in
            SearchResultRow(
                entity: result.entity,
                lyricSnippet: showsSnippet ? result.candidate.lyricSnippet.map { cleanMusic.maskText($0) } : nil,
                session: session
            )
            .equatable()
            .listRowBackground(Color.clear)
        }
    }

    private var loadMoreFooter: some View {
        HStack {
            Spacer()
            if loadMoreFailed {
                Button("Couldn't load more — Try again") {
                    session.loadMore()
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(AppTheme.textAccent)
                .buttonStyle(.borderless)
            } else {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Loading more results")
            }
            Spacer()
        }
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .onAppear {
            if !loadMoreFailed, !isLoadingMore { session.loadMore() }
        }
        .id(snapshot.sections.reduce(0) { $0 + $1.results.count })
    }
}

struct SearchSectionHeader: View {
    let title: String
    let seeAll: (() -> Void)?

    var body: some View {
        HStack {
            Text(LocalizedStringKey(title))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if let seeAll {
                Button("See all") {
                    Haptics.selection()
                    seeAll()
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.textAccent)
                .accessibilityLabel("See all \(title)")
            }
        }
    }
}

private struct SearchActivityIndicator: View {
    let isSearching: Bool

    var body: some View {
        ZStack {
            if isSearching {
                ProgressView()
                    .controlSize(.small)
                    .padding(AppSpacing.xs)
                    .liquidGlass(in: Circle())
                    .padding(.top, AppSpacing.xs)
                    .accessibilityLabel("Searching")
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: isSearching)
        .allowsHitTesting(false)
    }
}
