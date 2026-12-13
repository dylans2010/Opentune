import Foundation

/// Order-independent checksum over an index snapshot. Two snapshots with the
/// same content produce the same value even when rows arrive in a different
/// order, which makes it safe to compare a rebuilt index with a cached one.
enum SKIIndexChecksum {
    static func checksum(ids: [String]) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for id in ids.sorted() {
            for byte in id.utf8 {
                hash ^= UInt64(byte)
                hash = hash &* 0x0000_0100_0000_01b3
            }
            hash ^= 0x1f
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }

    static func checksum(records: [(id: String, fingerprint: String)]) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for record in records.sorted(by: { $0.id < $1.id }) {
            for byte in (record.id + ":" + record.fingerprint).utf8 {
                hash ^= UInt64(byte)
                hash = hash &* 0x0000_0100_0000_01b3
            }
        }
        return String(hash, radix: 16)
    }

    /// Compares two snapshots and names the first differing id, which is far
    /// more useful in a log than "checksums differ".
    static func firstDifference(_ lhs: [String: String], _ rhs: [String: String]) -> String? {
        let keys = Set(lhs.keys).union(rhs.keys).sorted()
        return keys.first { lhs[$0] != rhs[$0] }
    }
}
