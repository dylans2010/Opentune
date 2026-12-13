import Foundation

/// Guards that a ranking is deterministic.
///
/// Two calls with the same inputs must return the same order on every device.
/// A dictionary iteration leaking into a sort is the usual cause of a
/// non-deterministic list. The guard re-runs a caller-supplied ranking function
/// and compares the order, with a cheap pre-check for duplicate ids that would
/// make an order meaningless.
enum SKRDeterminismGuard {
    struct Check: Equatable, Sendable {
        var isDeterministic: Bool
        var hasDuplicates: Bool
        var length: Int
        var message: String
    }

    static func check(ids: [String]) -> Check {
        let duplicates = ids.count != Set(ids).count
        return Check(
            isDeterministic: !duplicates,
            hasDuplicates: duplicates,
            length: ids.count,
            message: duplicates ? "duplicate ids in the ranked list" : "ok"
        )
    }

    /// Runs `produce` twice and compares the orders.
    static func verify(_ produce: () -> [String]) -> Check {
        let first = produce()
        let second = produce()
        var result = check(ids: first)
        if first != second {
            result.isDeterministic = false
            result.message = "ordering changed between two identical runs"
        }
        return result
    }

    /// Removes later duplicates, keeping the first occurrence. A list built by
    /// this function always passes `check`.
    static func deDuplicate(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }

    /// A stable fingerprint for logs and cache keys: FNV-1a over the ids.
    static func fingerprint(_ ids: [String]) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for id in ids {
            for byte in id.utf8 {
                hash ^= UInt64(byte)
                hash = hash &* 0x0000_0100_0000_01b3
            }
            hash ^= 0x1F
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }
}
