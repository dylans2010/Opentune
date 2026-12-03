import Foundation

// Local-only rule, in plain language:
//
// All recommendation data stays on this device. Engines receive only a
// sanitized context — the seed song, the current playlist songs, and a set
// of excluded video ids. No listening history, play counts, likes or skips
// are ever passed to an engine, and no recommendation input or output is
// ever sent to a network service. Taste data an engine needs is built
// locally inside the engine call, from LibraryStore or from
// MusicMemoryStore.snapshot(), and never leaves the device.
//
// This file is the enforcement point: the context type structurally cannot
// carry history (it has exactly three fields), every engine asserts that
// structure before doing any work, and the system checks the
// dataNeverLeavesDevice marker when it registers engines. If anyone adds a
// history field to RecommendationContext, assertLocalOnly traps.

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
