import Foundation

public protocol MusicRecommendationEngine: Sendable {
    var id: String { get }
    var displayName: String { get }
    func recommend(context: RecommendationContext, limit: Int) async throws -> [Song]
}

public protocol MusicRecommendationPostprocessor: Sendable {
    func process(_ songs: [Song], context: RecommendationContext) async -> [Song]
}
