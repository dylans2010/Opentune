import Foundation
import OpenTuneCore
import SwiftUI

@MainActor
public final class RecommendationsCoordinator: ObservableObject {
    public static let shared = RecommendationsCoordinator()

    private var started = false

    private init() {}

    public func start() {
        guard !started else { return }
        started = true
        GlobalCacheManager.shared.register(RecommendationCache.shared)
    }

    func start(library: Library) {
        start()
        Task { @MainActor in
            UserMusicRecommendationManager.shared.start(library: library)
        }
        let store = library.intelligenceStore
        Task {
            await MusicRecommendationsSystem.shared.attach(store: store)
            await MusicRecommendationsSystem.shared.setPostprocessor(CleanMusicRecommendationPostprocessor())
            for engine in RecommendationEngines.default(libraryStore: store) {
                await MusicRecommendationsSystem.shared.register(engine)
            }
        }
    }
}
