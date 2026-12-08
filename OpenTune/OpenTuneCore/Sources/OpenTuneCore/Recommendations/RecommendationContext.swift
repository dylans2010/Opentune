import Foundation

public struct RecommendationContext: Sendable {
    public var seedSong: Song
    public var playlistSongs: [Song]
    public var excludedVideoIds: Set<String>

    public init(seedSong: Song, playlistSongs: [Song], excludedVideoIds: Set<String>) {
        self.seedSong = seedSong
        self.playlistSongs = playlistSongs
        self.excludedVideoIds = excludedVideoIds
    }

    public static func current(seed: Song, playlist: [Song], excluded: Set<String>) -> RecommendationContext {
        RecommendationContext(seedSong: seed, playlistSongs: playlist, excludedVideoIds: excluded)
    }
}
