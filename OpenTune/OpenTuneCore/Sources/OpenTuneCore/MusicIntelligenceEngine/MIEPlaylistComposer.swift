import Foundation

/// Selects and balances the final track list from ranked, eligible
/// candidates. Enforces artist/album distribution rules that only apply to
/// multi-artist requests, deduplicates recordings, and never pads with
/// ineligible music — shortfalls are reported, not filled.
public enum MIEPlaylistComposer {
    public struct Composition: Sendable {
        public var orderedCandidates: [MIECandidate]
        public var duplicatesRemoved: Int
        public var shortfall: Int
    }

    /// Composes up to `targetCount` tracks.
    /// - `locked`: candidates that must appear (user-locked tracks), already
    ///   validated; they consume slots first.
    public static func compose(
        ranked: [MIECandidate],
        intent: MIEGenerationIntent,
        targetCount: Int,
        locked: [MIECandidate] = []
    ) -> Composition {
        var duplicatesRemoved = 0
        var seenIds = Set<String>()
        var seenKeys = Set<String>()
        var pool: [MIECandidate] = []

        func consider(_ candidate: MIECandidate) -> Bool {
            let song = candidate.song
            guard !song.videoId.isEmpty || !song.isLocalTrack else { return false }
            if !seenIds.insert(song.videoId).inserted { duplicatesRemoved += 1; return false }
            let dupKey = LibraryDuplicates.key(for: song)
            if !dupKey.hasSuffix("\u{1F}") {
                if !seenKeys.insert(dupKey).inserted { duplicatesRemoved += 1; return false }
            }
            pool.append(candidate)
            return true
        }

        var lockedSongs: [MIECandidate] = []
        for candidate in locked where candidate.isEligible {
            if consider(candidate) { lockedSongs.append(candidate) }
        }
        for candidate in ranked where candidate.isEligible {
            if pool.count >= max(targetCount, lockedSongs.count) + 200 { break }
            _ = consider(candidate)
        }

        let remaining = max(0, targetCount - lockedSongs.count)
        let available = Array(pool.dropFirst(lockedSongs.count))
        let chosen = balance(available, intent: intent, count: remaining)
        var ordered = lockedSongs + chosen
        // Final dedupe pass on ordered output.
        var finalSeen = Set<String>()
        ordered = ordered.filter { finalSeen.insert($0.song.videoId).inserted }
        let shortfall = max(0, targetCount - ordered.count)
        return Composition(orderedCandidates: ordered, duplicatesRemoved: duplicatesRemoved, shortfall: shortfall)
    }

    /// Balances artist representation for multi-artist requests.
    private static func balance(_ pool: [MIECandidate], intent: MIEGenerationIntent, count: Int) -> [MIECandidate] {
        guard count > 0, !pool.isEmpty else { return [] }

        // Group-mode intents need interleaving across artist buckets.
        let anyGroup = intent.artistRequirements.filter { $0.mode == .anyRequestedArtist }
        let allGroup = intent.artistRequirements.filter { $0.mode == .allRequestedArtists }
        let singleArtistRequest = intent.artistRequirements.contains { $0.mode == .requiredArtist || $0.mode == .primaryArtistOnly || $0.mode == .soloArtistOnly || $0.mode == .featuredArtistOnly }

        if !anyGroup.isEmpty {
            return interleave(byArtist: pool, matching: anyGroup.map(\.name), count: count)
        }
        if !allGroup.isEmpty {
            // All artists on every track: ordering only needs album/energy
            // variety — keep rank order but avoid consecutive same-artist runs
            // is unnecessary since every track contains all artists.
            return Array(pool.prefix(count))
        }
        _ = singleArtistRequest
        return Array(pool.prefix(count))
    }

    /// Round-robins candidates across the requested artists so "Drake and
    /// The Weeknd" yields a balanced mix rather than all of one artist.
    private static func interleave(byArtist pool: [MIECandidate], matching names: [String], count: Int) -> [MIECandidate] {
        var buckets: [Int: [MIECandidate]] = [:]
        var unclassified: [MIECandidate] = []
        for candidate in pool {
            let analysis = MIENameMatcher.analyze(candidate.song)
            var placed = false
            for (index, name) in names.enumerated() {
                if MIENameMatcher.position(of: name, in: analysis) != nil {
                    buckets[index, default: []].append(candidate)
                    placed = true
                    break
                }
            }
            if !placed { unclassified.append(candidate) }
        }
        var result: [MIECandidate] = []
        let indices = buckets.keys.sorted()
        var position = 0
        while result.count < count {
            var progressed = false
            for index in indices {
                let bucket = buckets[index] ?? []
                if position < bucket.count {
                    result.append(bucket[position])
                    progressed = true
                    if result.count >= count { break }
                }
            }
            if !progressed { break }
            position += 1
        }
        for candidate in unclassified where result.count < count {
            result.append(candidate)
        }
        return result
    }

    /// Resolves the target track count from the intent: explicit count,
    /// duration estimate, or length preset.
    public static func targetCount(for intent: MIEGenerationIntent, length: PlaylistGenerationRequest.Length) -> Int {
        if let count = intent.targetSongCount { return min(500, max(1, count)) }
        if let duration = intent.targetDurationMs {
            // Estimate ~3.5 minutes per song, bounded.
            let estimate = Int(duration / 210_000)
            return min(300, max(10, estimate))
        }
        switch length {
        case .automatic: return 30
        case .short: return 15
        case .medium: return 30
        case .long: return 50
        case .extended: return 100
        }
    }
}
