import Foundation

/// Bounded top-k selection with a stable order.
///
/// Search results are cut to a page size many times per keystroke. Sorting the
/// whole candidate list allocates a copy every time; this type keeps a small
/// array of the best `k` entries in order and returns it. Worst case is
/// `O(n·k)` with a tiny constant, which is cheaper than a full sort for
/// `n ≫ k`.
enum SKRTopKSelector {
    struct Entry: Equatable, Sendable {
        var id: String
        var score: Double
    }

    static func topK(_ entries: [Entry], k: Int) -> [Entry] {
        guard k > 0 else { return [] }
        var best: [Entry] = []
        best.reserveCapacity(min(k, entries.count))
        for entry in entries {
            if best.count == k, let worst = best.last, entry.score <= worst.score {
                // Equal score still goes in when the id sorts earlier, so the
                // picked set matches a full stable sort.
                if entry.score < worst.score || entry.id >= worst.id { continue }
            }
            let insertAt = firstIndex(where: entry, ranksBefore: best) ?? best.count
            best.insert(entry, at: insertAt)
            if best.count > k { best.removeLast() }
        }
        return best
    }

    /// First position where `entry` belongs: higher score first, then id.
    private static func firstIndex(where entry: Entry, ranksBefore list: [Entry]) -> Int? {
        for (index, other) in list.enumerated() {
            if entry.score > other.score { return index }
            if entry.score == other.score, entry.id < other.id { return index }
        }
        return nil
    }

    /// How many entries were discarded — logged by the funnel diagnostics.
    static func discardedCount(_ entries: [Entry], k: Int) -> Int {
        max(0, entries.count - k)
    }
}
