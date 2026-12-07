import Foundation

/// Builds candidates from the real library. Signals come from Music Memory,
/// the downloaded registry, dates the library already stores and measured
/// audio analyses; nothing is synthesized.
public enum SmartShuffleCandidateFactory {
    public static func candidates(
        songs: [Song],
        context: SmartShuffleContext,
        memory: MusicMemorySnapshot,
        now: Date,
        downloadedIds: Set<String>,
        addedDates: [String: Date] = [:],
        analyses: [String: TrackAudioAnalysis] = [:],
        externalScores: [String: (score: Double, confidence: Double)] = [:],
        externalIds: Set<String> = [],
        rediscoveryIds: Set<String> = [],
        libraryPlayCounts: [String: Int] = [:],
        libraryLikedIds: Set<String> = []
    ) -> [SmartShuffleCandidate] {
        var seen = Set<String>()
        var result: [SmartShuffleCandidate] = []
        result.reserveCapacity(songs.count)
        for song in songs where !song.videoId.isEmpty && seen.insert(song.videoId).inserted {
            let origin: SmartShuffleOrigin
            if externalIds.contains(song.videoId) {
                origin = .recommendation
            } else if rediscoveryIds.contains(song.videoId) {
                origin = .rediscovery
            } else if context.contextVideoIds.contains(song.videoId) || context.contextVideoIds.isEmpty {
                origin = .context
            } else {
                origin = .library
            }
            let external = externalScores[song.videoId]
            let signals = SmartShuffleSignals.from(
                song,
                memory: memory,
                now: now,
                isDownloaded: downloadedIds.contains(song.videoId),
                recommendationScore: external?.score,
                recommendationConfidence: external?.confidence ?? 0,
                addedAt: addedDates[song.videoId],
                audio: analyses[song.videoId],
                libraryPlays: libraryPlayCounts[song.videoId],
                libraryLiked: libraryLikedIds.contains(song.videoId)
            )
            result.append(SmartShuffleCandidate(song: song, origin: origin, signals: signals))
        }
        return result
    }

    /// Songs from the current queue that were queued by hand. Smart Shuffle
    /// never reorders or deletes them.
    public static func manualSongs(_ upNext: [Song], isManual: (Song) -> Bool) -> [Song] {
        upNext.filter(isManual)
    }
}
