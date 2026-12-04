// Thin app-side coordinator for the recommendations system.
//
// This file only orchestrates: it registers the disposable recommendations
// cache with `GlobalCacheManager` and hands the library store to the Core
// system at launch, mirroring how `IntelligenceBootstrap.start` registers
// `IntelligenceFeatureCache` and the other intelligence caches. It contains
// no recommendation logic — that lives in
// `OpenTuneCore/Recommendations/` (`MusicRecommendationsSystem`,
// `RecommendationCache`). It does not touch `Player`.
//
// Launch hook (one line, in `OpenTuneApp.init`, next to
// `IntelligenceBootstrap.start`):
//     RecommendationsCoordinator.shared.start(library: library)
// The no-argument `start()` is for contexts where the library is not
// available yet; it registers the cache only, and the store can be attached
// later through `start(library:)`.

import Foundation
import OpenTuneCore
import SwiftUI

/// App-side entry point for recommendations. Cheap at launch: register and
/// attach only; all fetching, ranking, and caching happen in Core, deferred
/// until a song starts playing.
@MainActor
public final class RecommendationsCoordinator: ObservableObject {
    public static let shared = RecommendationsCoordinator()

    private var started = false

    private init() {}

    /// Registers the recommendations cache with `GlobalCacheManager` so it
    /// is measured, pruned, and cleared with the other disposable caches.
    /// Safe to call more than once; later calls are no-ops.
    public func start() {
        guard !started else { return }
        started = true
        GlobalCacheManager.shared.register(RecommendationCache.shared)
    }

    /// Full launch wiring: registers the cache, attaches the library
    /// store the Core system builds its local taste profile from, and
    /// registers the default engine set (five Swift engines plus the
    /// native C taste engine) with the system. The built-in catalog
    /// engine is registered by `MusicRecommendationsSystem` itself.
    func start(library: Library) {
        start()
        // RecommendationKit's application integration boundary. The
        // package learns from the same listening event bus and serves
        // recommendations through `UserMusicRecommendationManager`.
        Task { @MainActor in
            UserMusicRecommendationManager.shared.start(library: library)
        }
        let store = library.intelligenceStore
        Task {
            await MusicRecommendationsSystem.shared.attach(store: store)
            for engine in RecommendationEngines.default(libraryStore: store) {
                await MusicRecommendationsSystem.shared.register(engine)
            }
        }
    }
}
