import Foundation

public enum SearchOriginIntelligence {
    public static func strictAnchor(for request: RecommendationRequest) -> MusicItem? {
        guard isSearchOrigin(request) else { return nil }
        return request.context.searchAnchor?.item
    }

    public static func isSearchOrigin(_ request: RecommendationRequest) -> Bool {
        let marked = request.context.playbackOrigin?.kind == .search
            || request.context.playbackOrigin?.kind == .siri
            || request.context.searchAnchor != nil
        guard marked else { return false }
        return request.consumer == .automaticQueue
            || request.consumer == .search
            || request.policy.objective == .search
    }
}
