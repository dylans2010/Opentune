import Foundation

/// Stable document fingerprint from the fields that change search behaviour.
/// Two documents with the same fingerprint can be skipped by an incremental
/// sync; a changed title, artist or album always changes the fingerprint.
enum SKIDocumentFingerprint {
    static func make(
        title: String,
        artist: String,
        album: String?,
        lyricsRevision: Int? = nil
    ) -> String {
        var hasher = Hasher()
        hasher.combine(normalized(title))
        hasher.combine(normalized(artist))
        hasher.combine(normalized(album ?? ""))
        hasher.combine(lyricsRevision ?? 0)
        let value = UInt64(bitPattern: Int64(hasher.finalize()))
        return String(value, radix: 16)
    }

    /// Deterministic across launches: the value is derived only from the text,
    /// not from a randomized seed, so persisted snapshots stay comparable.
    static func stable(_ text: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in normalized(text).utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }

    private static func normalized(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
