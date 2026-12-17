import Foundation

/// Orders the composed tracks for playback: honours an explicit energy arc,
/// opens on a strong track, closes lower, smooths energy transitions, and
/// avoids repetitive artist/album patterns — without ever dropping a track or
/// violating the single-artist rule (no diversity enforcement there).
public enum MIESequenceOptimizer {
    public struct OrderedResult: Sendable {
        public var songs: [Song]
        public var reordered: Bool
    }

    /// Reorders candidate songs. `preserveOrderHint` keeps composer order
    /// (e.g., user asked for a specific sequence).
    public static func optimize(
        candidates: [MIECandidate],
        intent: MIEGenerationIntent,
        preserveOrder: Bool = false
    ) -> OrderedResult {
        let songs = candidates.map(\.song)
        guard songs.count > 2, !preserveOrder, intent.preserveOrderHint == false else {
            return OrderedResult(songs: songs, reordered: false)
        }

        let profiles = Dictionary(uniqueKeysWithValues: songs.map { ($0.videoId.isEmpty ? $0.title : $0.videoId, MIESemanticAnalyzer.profile(for: $0, intent: intent)) })
        func energy(of song: Song) -> Double {
            profiles[song.videoId.isEmpty ? song.title : song.videoId]?.energy ?? 0.5
        }
        func score(of song: Song) -> Double {
            candidates.first(where: { $0.song.videoId == song.videoId })?.score ?? 0.5
        }

        var ordered: [Song]
        if let arc = intent.energyArc {
            ordered = arcOrder(songs, energy: energy, start: arc.start, end: arc.end)
        } else {
            ordered = smoothOrder(songs, energy: energy, score: score, intent: intent)
        }
        return OrderedResult(songs: ordered, reordered: ordered != songs)
    }

    /// Sorts songs into a linear energy progression from `start` to `end`.
    /// Within each energy band the rank score decides order.
    private static func arcOrder(_ songs: [Song], energy: (Song) -> Double, start: Double, end: Double) -> [Song] {
        let direction = end >= start ? 1.0 : -1.0
        return songs.sorted { lhs, rhs in
            let el = energy(lhs), er = energy(rhs)
            // Position along arc: 0 at start energy, 1 at end energy.
            let span = max(0.001, abs(end - start))
            let pl = direction > 0 ? (el - start) / span : (start - el) / span
            let pr = direction > 0 ? (er - start) / span : (start - er) / span
            if abs(pl - pr) > 0.001 { return pl < pr }
            return lhs.videoId < rhs.videoId
        }
    }

    /// Greedy smooth ordering: strong mid-energy opener, then each next track
    /// minimises energy jump plus repetition penalties.
    private static func smoothOrder(_ songs: [Song], energy: (Song) -> Double, score: (Song) -> Double, intent: MIEGenerationIntent) -> [Song] {
        guard !songs.isEmpty else { return [] }
        let singleArtist = intent.artistRequirements.contains {
            [.requiredArtist, .primaryArtistOnly, .soloArtistOnly, .featuredArtistOnly].contains($0.mode)
        } && !intent.artistRequirements.contains { $0.mode == .anyRequestedArtist || $0.mode == .allRequestedArtists }

        // Opener: highest score among the middle-energy half.
        let sortedByScore = songs.sorted { score($0) > score($1) }
        let opener = sortedByScore.first { energy($0) > 0.3 && energy($0) < 0.8 } ?? sortedByScore.first!
        var remaining = songs.filter { $0.videoId != opener.videoId }
        var ordered = [opener]

        while !remaining.isEmpty {
            let lastEnergy = energy(ordered.last!)
            let lastArtist = MIENameMatcher.normalize(MusicMemorySnapshot.primaryArtist(ordered.last!.artist))
            let lastAlbum = MIENameMatcher.normalize(ordered.last!.albumName ?? "")
            var bestIndex = 0
            var bestCost = Double.infinity
            for (index, candidate) in remaining.enumerated() {
                var cost = abs(energy(candidate) - lastEnergy) * 0.6
                cost -= score(candidate) * 0.35
                if !singleArtist {
                    let artist = MIENameMatcher.normalize(MusicMemorySnapshot.primaryArtist(candidate.artist))
                    if artist == lastArtist { cost += 0.22 }
                    let album = MIENameMatcher.normalize(candidate.albumName ?? "")
                    if !album.isEmpty, album == lastAlbum { cost += 0.18 }
                }
                // Penalise three-in-a-row same artist anywhere in recent tail.
                if ordered.count >= 2, !singleArtist {
                    let tailArtists = ordered.suffix(2).map { MIENameMatcher.normalize(MusicMemorySnapshot.primaryArtist($0.artist)) }
                    let candidateArtist = MIENameMatcher.normalize(MusicMemorySnapshot.primaryArtist(candidate.artist))
                    if tailArtists.allSatisfy({ $0 == candidateArtist }) { cost += 0.3 }
                }
                if cost < bestCost { bestCost = cost; bestIndex = index }
            }
            ordered.append(remaining.remove(at: bestIndex))
        }

        // Cooler ending: if the tail's last track is the highest-energy one,
        // swap it with the lowest-energy remaining tail candidate.
        if ordered.count > 4 {
            let tailStart = max(1, ordered.count - 3)
            var tail = Array(ordered[tailStart...])
            if let hottest = tail.max(by: { energy($0) < energy($1) }), energy(hottest) > 0.75 {
                if let coolest = tail.min(by: { energy($0) < energy($1) }), energy(coolest) < energy(hottest) - 0.2 {
                    if let hi = tail.firstIndex(where: { $0.videoId == hottest.videoId }),
                       let lo = tail.firstIndex(where: { $0.videoId == coolest.videoId }) {
                        tail[hi] = coolest
                        tail[lo] = hottest
                        ordered.replaceSubrange(tailStart..., with: tail)
                    }
                }
            }
        }
        return ordered
    }
}
