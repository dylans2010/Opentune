import Foundation
import OpenTuneCore
import SwiftUI

/// App-side adapter for UserMusicChoicesEngine.
///
/// Gathers signals the app already owns (library document, Music Memory,
/// recent searches, catalog candidates) and coordinates multi-stage
/// recommendations, real catalog enrichment, and cursor-based pagination.
@MainActor
final class UserMusicChoicesCoordinator: ObservableObject {
    static let shared = UserMusicChoicesCoordinator()

    @Published private(set) var sections: [UserMusicChoiceSection] = []
    @Published private(set) var isRefreshing = false
    @Published private(set) var isLoadingMore = false
    @Published private(set) var hasMore = true

    private let cache = UserMusicChoicesCache.shared
    private var cursor: UserMusicChoicesCursor = .initial
    private var lastSignature = ""
    private var lastRefresh: Date = .distantPast
    private var activated = false

    private init() {
        GlobalCacheManager.shared.register(cache)
    }

    private var isPersonalizationEnabled: Bool {
        UserDefaults.standard.object(forKey: "discovery.personalizationEnabled") as? Bool ?? true
    }

    /// Loads the last snapshot (even a stale one) so the browse state is never
    /// empty on launch, then refreshes from current signals.
    func activate(library: Library) {
        guard !activated else { return }
        activated = true
        Task { [weak self] in
            guard let self else { return }
            if self.isPersonalizationEnabled, let cached = await self.cache.load(allowStale: true) {
                self.lastSignature = cached.contextSignature
                self.lastRefresh = cached.generatedAt
                self.cursor = cached.cursor
                self.hasMore = cached.cursor.hasMore
                if self.sections != cached.sections { self.sections = cached.sections }
            }
            await self.refresh(library: library)
        }
    }

    func refresh(library: Library, force: Bool = false) async {
        guard isPersonalizationEnabled else {
            if !sections.isEmpty { sections = [] }
            hasMore = false
            return
        }
        guard !isRefreshing else { return }

        let store = library.intelligenceStore
        let memory = MusicMemoryManager.shared.snapshot
        let searches = library.searches
        let fresh = library.personalizedFreshCandidates
        let now = Date()

        let signature = await Task.detached(priority: .utility) {
            UserMusicChoicesEngine.signature(
                store: store,
                memory: memory,
                searchHistory: searches,
                freshCount: fresh.count,
                now: now
            )
        }.value

        let isStale = now.timeIntervalSince(lastRefresh) > 900
        guard force || sections.isEmpty || signature != lastSignature || isStale else { return }

        isRefreshing = true
        defer { isRefreshing = false }

        let baseSnapshot = await Task.detached(priority: .utility) {
            UserMusicChoicesEngine.generate(
                from: store,
                memory: memory,
                searchHistory: searches,
                freshCandidates: fresh,
                now: now
            )
        }.value

        lastSignature = baseSnapshot.contextSignature
        lastRefresh = baseSnapshot.generatedAt
        cursor = baseSnapshot.cursor
        hasMore = baseSnapshot.cursor.hasMore
        if sections != baseSnapshot.sections { sections = baseSnapshot.sections }

        let online = await NetworkMonitor.shared.isOnline
        let priority: BackgroundWorkPriority = force ? .userRequested : .aiAndTranslation
        let enriched = await BackgroundWorkCoordinator.shared.run(lane: .intelligence, priority: priority) {
            await UserMusicChoicesEngine.enrichInitial(
                snapshot: baseSnapshot,
                store: store,
                memory: memory,
                searchHistory: searches,
                isOnline: online,
                now: now
            )
        }

        cursor = enriched.cursor
        hasMore = enriched.cursor.hasMore
        if sections != enriched.sections { sections = enriched.sections }
        await cache.save(enriched)
    }

    func loadMore(library: Library) async {
        guard isPersonalizationEnabled, !isLoadingMore, !isRefreshing, hasMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }

        let store = library.intelligenceStore
        let memory = MusicMemoryManager.shared.snapshot
        let searches = library.searches
        let currentCursor = cursor
        let online = await NetworkMonitor.shared.isOnline
        let now = Date()

        let result = await Task.detached(priority: .userInitiated) {
            await UserMusicChoicesEngine.loadMore(
                from: store,
                memory: memory,
                searchHistory: searches,
                cursor: currentCursor,
                isOnline: online,
                now: now
            )
        }.value

        cursor = result.cursor
        hasMore = result.cursor.hasMore

        let existingIds = Set(sections.map(\.id))
        let freshSections = result.sections.filter { !existingIds.contains($0.id) }
        if !freshSections.isEmpty {
            sections.append(contentsOf: freshSections)
            let updatedSnapshot = UserMusicChoicesSnapshot(
                generatedAt: lastRefresh == .distantPast ? now : lastRefresh,
                contextSignature: lastSignature,
                sections: sections,
                cursor: cursor
            )
            await cache.save(updatedSnapshot)
        }
    }
}

// MARK: - Shared Recommendation Shelf Views

struct UserMusicChoicesShelfView: View {
    @PlayerHandle private var player
    @EnvironmentObject private var library: Library
    @Environment(\.openRoute) private var openRoute

    let section: UserMusicChoiceSection
    let onSeeAllCollection: (TrackCollectionSelection) -> Void
    var onSeeAllBrowse: ((String, [ShelfItem]) -> Void)? = nil

    private var sectionSongs: [Song] {
        if !section.songs.isEmpty { return section.songs }
        return section.resolvedItems.compactMap { item in
            if case .song(let song) = item { return song }
            return nil
        }
    }

    var body: some View {
        ShelfSection(
            title: section.title,
            strapline: section.subtitle,
            seeAll: seeAllAction
        ) {
            let items = section.resolvedItems
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                itemView(item, index: index)
            }
        }
    }

    private var seeAllAction: (() -> Void)? {
        let songs = sectionSongs
        if !songs.isEmpty {
            return {
                onSeeAllCollection(
                    TrackCollectionSelection(
                        title: section.title,
                        subtitle: section.subtitle,
                        songs: songs
                    )
                )
            }
        }
        let shelfItems = section.resolvedItems.map(\.asShelfItem)
        if !shelfItems.isEmpty, let onSeeAllBrowse {
            return { onSeeAllBrowse(section.title, shelfItems) }
        }
        return nil
    }

    @ViewBuilder
    private func itemView(_ item: UserMusicChoiceItem, index: Int) -> some View {
        switch item {
        case .song(let song):
            Button {
                Haptics.selection()
                let songs = sectionSongs
                if let songIndex = songs.firstIndex(where: { $0.videoId == song.videoId }) {
                    player.play(songs, from: songIndex, source: .named(section.title))
                } else {
                    player.play([song], source: .named(section.title))
                }
            } label: {
                MediaCard(
                    title: song.title,
                    subtitle: song.artist,
                    thumbnailUrl: song.thumbnailUrl,
                    explicit: song.isExplicit == true
                )
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button {
                    player.play([song], source: .named(section.title))
                } label: {
                    Label("Play", systemImage: "play.fill")
                }
                Button {
                    player.playNext(song)
                } label: {
                    Label("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward")
                }
                Button {
                    library.toggleLike(song)
                } label: {
                    Label(
                        library.isLiked(song) ? "Remove Like" : "Like",
                        systemImage: library.isLiked(song) ? "heart.slash" : "heart"
                    )
                }
            }
            .accessibilityLabel(Text(song.title + " by " + song.artist))

        case .browse(let browse):
            Button {
                Haptics.selection()
                openRoute?(.of(browseId: browse.browseId, title: browse.title))
            } label: {
                MediaCard(
                    title: browse.title,
                    subtitle: browse.subtitle,
                    thumbnailUrl: browse.thumbnailUrl,
                    explicit: browse.explicit,
                    isCircle: browse.type == .artist
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(browse.title + (browse.subtitle.isEmpty ? "" : ", " + browse.subtitle)))

        case .collection(let collection):
            Button {
                Haptics.selection()
                if let browseId = collection.browseId {
                    openRoute?(.of(browseId: browseId, title: collection.title))
                } else {
                    onSeeAllCollection(
                        TrackCollectionSelection(
                            title: collection.title,
                            subtitle: collection.subtitle,
                            songs: collection.songs
                        )
                    )
                }
            } label: {
                MediaCard(
                    title: collection.title,
                    subtitle: collection.subtitle,
                    thumbnailUrl: collection.thumbnailUrl ?? collection.songs.first?.thumbnailUrl
                )
            }
            .buttonStyle(.plain)
            .contextMenu {
                if !collection.songs.isEmpty {
                    Button {
                        player.play(collection.songs, source: .named(collection.title))
                    } label: {
                        Label("Play Collection", systemImage: "play.fill")
                    }
                    Button {
                        ShuffleModePresenter.shared.activate(for: player, songs: collection.songs, source: .named(collection.title))
                    } label: {
                        Label("Shuffle Collection", systemImage: "shuffle")
                    }
                }
            }
            .accessibilityLabel(Text(collection.title + (collection.subtitle.isEmpty ? "" : ", " + collection.subtitle)))
        }
    }
}

struct UserMusicChoicesLoadMoreFooter: View {
    let isLoading: Bool
    let hasMore: Bool
    let onLoadMore: () -> Void

    var body: some View {
        if hasMore || isLoading {
            HStack(spacing: AppSpacing.sm) {
                Spacer()
                ProgressView()
                Text("Loading More Recommendations…")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(AppTheme.subtle)
                Spacer()
            }
            .padding(.vertical, AppSpacing.md)
            .onAppear {
                onLoadMore()
            }
        }
    }
}
