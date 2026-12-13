import Foundation

/// Estimates the on-disk size of index records before writing them, so a
/// caller can decide whether a compaction is worth the I/O.
enum SKIByteSizeEstimator {
    /// Rough per-row overhead of the SQLite page plus the row header.
    static let rowOverhead = 24

    static func estimateRecord(id: String, title: String, artist: String, body: String) -> Int {
        rowOverhead + id.utf8.count + title.utf8.count + artist.utf8.count + body.utf8.count
    }

    static func estimateBatch(_ records: [(id: String, title: String, artist: String, body: String)]) -> Int {
        records.reduce(0) { $0 + estimateRecord(id: $1.id, title: $1.title, artist: $1.artist, body: $1.body) }
    }

    /// Human-readable form for diagnostics — "1.4 MB".
    static func formatted(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    /// True when the batch is large enough that writing it in one transaction
    /// is cheaper than many small ones.
    static func prefersSingleTransaction(_ bytes: Int) -> Bool {
        bytes > 64 * 1024
    }
}
