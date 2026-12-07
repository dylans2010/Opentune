import Foundation

/// Queue construction helpers. Manual queue entries always keep their place and
/// their order; generated songs fill the automatic part of the queue, and an
/// external recommendation is never written into a playlist — it only joins the
/// playback queue.
public enum SmartShuffleQueueBuilder {
    public struct Plan: Sendable {
        public var songs: [Song]
        public var recommendationIds: Set<String>
        public var manualIds: Set<String>
        public var originalIds: Set<String>

        public init(
            songs: [Song],
            recommendationIds: Set<String> = [],
            manualIds: Set<String> = [],
            originalIds: Set<String> = []
        ) {
            self.songs = songs
            self.recommendationIds = recommendationIds
            self.manualIds = manualIds
            self.originalIds = originalIds
        }
    }

    /// Keeps manually queued songs ahead of the generated part, preserving
    /// their relative order and removing duplicates from the generated list.
    public static func merge(manual: [Song], generated: [Song]) -> [Song] {
        var seen = Set<String>()
        var result: [Song] = []
        result.reserveCapacity(manual.count + generated.count)
        for song in manual where seen.insert(song.videoId).inserted {
            result.append(song)
        }
        for song in generated where seen.insert(song.videoId).inserted {
            result.append(song)
        }
        return result
    }

    /// Spreads external suggestions through the upcoming list so a session does
    /// not become a block of unrelated tracks.
    public static func interleave(recommendations: [Song], into songs: [Song]) -> [Song] {
        guard !recommendations.isEmpty, !songs.isEmpty else { return songs + recommendations }
        let stride = max(2, songs.count / (recommendations.count + 1))
        var result: [Song] = []
        var remaining = recommendations[...]
        for (offset, song) in songs.enumerated() {
            result.append(song)
            if (offset + 1) % stride == 0, let pick = remaining.popFirst() {
                result.append(pick)
            }
        }
        result.append(contentsOf: remaining)
        return result
    }

    /// Appends newly generated songs to an existing automatic queue without
    /// touching what is already there. Only songs not already present and not
    /// excluded are added.
    public static func replenish(existing: [Song], generated: [Song], limit: Int = .max) -> [Song] {
        guard limit > 0 else { return existing }
        var seen = Set(existing.map(\.videoId))
        var result = existing
        var added = 0
        for song in generated where !seen.contains(song.videoId) {
            result.append(song)
            seen.insert(song.videoId)
            added += 1
            if added >= limit { break }
        }
        return result
    }

    public static func plan(
        contextSongs: [Song],
        generated: [Song],
        recommendations: [Song],
        manualSongs: [Song]
    ) -> Plan {
        let originalIds = Set(contextSongs.map(\.videoId))
        let recommendationIds = Set(recommendations.map(\.videoId))
        let merged = merge(manual: manualSongs, generated: interleave(recommendations: recommendations, into: generated))
        return Plan(
            songs: merged,
            recommendationIds: recommendationIds,
            manualIds: Set(manualSongs.map(\.videoId)),
            originalIds: originalIds
        )
    }
}
