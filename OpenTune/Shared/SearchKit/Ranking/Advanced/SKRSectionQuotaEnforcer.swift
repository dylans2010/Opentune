import Foundation

/// Caps how many results of one kind may appear in a section.
///
/// The results page shows Songs, Artists, Albums and Playlists. Without a quota
/// a strong catalogue match can fill every slot and hide an artist the user
/// clearly meant. The enforcer keeps a minimum for each kind, then fills the
/// rest in rank order.
enum SKRSectionQuotaEnforcer {
    struct Entry: Equatable, Sendable {
        var id: String
        var kind: String
        var score: Double
    }

    /// `minimums` guarantees at least that many per kind (subject to supply);
    /// `maximums` caps a kind. Missing entries are unlimited.
    static func enforce(
        _ entries: [Entry],
        minimums: [String: Int] = [:],
        maximums: [String: Int] = [:],
        total: Int
    ) -> [Entry] {
        var pooled = entries.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.id < rhs.id
        }
        var picked: [Entry] = []
        var kindCounts: [String: Int] = [:]

        // Pass 1 — guaranteed minimums, best first.
        for (kind, minimum) in minimums.sorted(by: { $0.key < $1.key }) where minimum > 0 {
            var taken = 0
            for entry in pooled where entry.kind == kind && taken < minimum {
                guard picked.count < total else { break }
                guard admits(entry, kindCounts: kindCounts, maximums: maximums) else { break }
                picked.append(entry)
                kindCounts[kind, default: 0] += 1
                taken += 1
            }
            if taken > 0 {
                let takenIDs = Set(picked.map(\.id))
                pooled.removeAll { takenIDs.contains($0.id) }
            }
        }

        // Pass 2 — fill remaining slots in rank order.
        for entry in pooled {
            guard picked.count < total else { break }
            guard admits(entry, kindCounts: kindCounts, maximums: maximums) else { continue }
            picked.append(entry)
            kindCounts[entry.kind, default: 0] += 1
        }
        return picked
    }

    private static func admits(_ entry: Entry, kindCounts: [String: Int], maximums: [String: Int]) -> Bool {
        guard let cap = maximums[entry.kind] else { return true }
        return (kindCounts[entry.kind] ?? 0) < cap
    }

    /// Per-kind counts for the section header.
    static func counts(_ entries: [Entry]) -> [(kind: String, count: Int)] {
        var counts: [String: Int] = [:]
        for entry in entries { counts[entry.kind, default: 0] += 1 }
        return counts.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }
}
