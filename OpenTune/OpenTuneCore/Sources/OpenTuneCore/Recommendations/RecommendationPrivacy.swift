import Foundation

public enum RecommendationPrivacy {
    public static let dataNeverLeavesDevice = true

    public static let allowedContextFields: Set<String> = ["seedSong", "playlistSongs", "excludedVideoIds"]

    public static func assertLocalOnly(context: RecommendationContext) {
        let labels = Set(Mirror(reflecting: context).children.compactMap(\.label))
        precondition(
            labels == allowedContextFields,
            "RecommendationContext must carry only seedSong, playlistSongs and excludedVideoIds — no history, play counts, likes or skips"
        )
    }

    public static func sanitizedContext(
        seedSong: Song,
        playlistSongs: [Song],
        excludedVideoIds: Set<String>
    ) -> RecommendationContext {
        let context = RecommendationContext(seedSong: seedSong, playlistSongs: playlistSongs, excludedVideoIds: excludedVideoIds)
        assertLocalOnly(context: context)
        return context
    }

    public static func checkRegistration(_ engines: [any MusicRecommendationEngine]) {
        precondition(dataNeverLeavesDevice, "Recommendations must stay local-only")
        precondition(!engines.isEmpty, "At least one recommendation engine must be registered")
    }
}
