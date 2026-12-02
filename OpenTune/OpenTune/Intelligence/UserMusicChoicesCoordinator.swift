import Foundation
import OpenTuneCore
import SwiftUI

/// App-side adapter for UserMusicChoicesEngine.
///
/// It gathers the signals the app already owns (library document, Music Memory,
/// recent searches, catalog candidates), regenerates the rows off the main
/// actor and republishes them for the Search browse state. Nothing here invents
/// content: when the engine cannot ground a row, the row simply does not exist.
@MainActor
final class UserMusicChoicesCoordinator: ObservableObject {
    static let shared = UserMusicChoicesCoordinator()

    @Published private(set) var sections: [UserMusicChoiceSection] = []
    @Published private(set) var isRefreshing = false

    private let cache = UserMusicChoicesCache.shared
    private var lastSignature = ""
    private var lastRefresh: Date = .distantPast
    private var activated = false

    private init() {
        GlobalCacheManager.shared.register(cache)
    }

    /// Loads the last snapshot (even a stale one) so the browse state is never
    /// empty on launch, then refreshes from current signals.
    func activate(library: Library) {
        guard !activated else { return }
        activated = true
        Task { [weak self] in
            guard let self else { return }
            if let cached = await self.cache.load(allowStale: true) {
                self.lastSignature = cached.contextSignature
                self.lastRefresh = cached.generatedAt
                if self.sections != cached.sections { self.sections = cached.sections }
            }
            await self.refresh(library: library)
        }
    }

    func refresh(library: Library, force: Bool = false) async {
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

        let snapshot = await Task.detached(priority: .utility) {
            UserMusicChoicesEngine.generate(
                from: store,
                memory: memory,
                searchHistory: searches,
                freshCandidates: fresh,
                now: now
            )
        }.value

        lastSignature = snapshot.contextSignature
        lastRefresh = snapshot.generatedAt
        if sections != snapshot.sections { sections = snapshot.sections }
        await cache.save(snapshot)
    }
}
