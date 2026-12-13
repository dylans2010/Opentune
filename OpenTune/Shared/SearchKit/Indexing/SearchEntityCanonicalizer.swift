import Foundation
import OpenTuneCore

/// A stable identity for the "same" musical entity across providers.
/// Equal keys mean two candidates describe the same song, album or artist
/// even when their provider identifiers disagree.
struct SearchEntityCanonicalKey: Hashable, Sendable {
    var kind: SearchEntityKind
    var value: String
}

enum SearchEntityCanonicalizer {
    /// Song durations within this window are treated as the same recording.
    static let durationBucketMs: Int64 = 4_000

    static func key(for entity: SearchEntity) -> SearchEntityCanonicalKey {
        if let isrc = entity.isrc?.trimmingCharacters(in: .whitespacesAndNewlines), !isrc.isEmpty {
            return SearchEntityCanonicalKey(kind: entity.kind, value: "isrc:" + isrc.uppercased())
        }
        let signature = SearchVersionParser.signature(for: entity.title)
        let title = signature.baseTitle.isEmpty ? SearchText.normalizedKey(entity.title) : signature.baseTitle
        let artist = primaryArtist(entity.artistName)
        var parts = [title]
        if !artist.isEmpty { parts.append(artist) }
        if entity.kind == .song, entity.durationMs > 0 {
            parts.append("d" + String(entity.durationMs / durationBucketMs))
        }
        if entity.kind == .album, let year = entity.releaseYear {
            parts.append("y" + String(year))
        }
        if !entity.providerIdentifier.isEmpty, artist.isEmpty, title.isEmpty {
            return SearchEntityCanonicalKey(kind: entity.kind, value: "pid:" + entity.providerIdentifier)
        }
        return SearchEntityCanonicalKey(kind: entity.kind, value: parts.joined(separator: "\u{1F}"))
    }

    /// Whether two entities resolve to the same canonical identity.
    static func isDuplicate(_ lhs: SearchEntity, _ rhs: SearchEntity) -> Bool {
        lhs.kind == rhs.kind && key(for: lhs) == key(for: rhs)
    }

    /// Groups candidates that share a canonical key — one representative per
    /// real-world entity for cross-provider deduplication.
    static func grouped(_ candidates: [SearchCandidate]) -> [SearchEntityCanonicalKey: [SearchCandidate]] {
        var groups: [SearchEntityCanonicalKey: [SearchCandidate]] = [:]
        for candidate in candidates {
            groups[key(for: candidate.entity), default: []].append(candidate)
        }
        return groups
    }

    /// The first credited artist of a collaboration — "A feat. B" and
    /// "A" canonicalize together while "B feat. A" does not.
    private static func primaryArtist(_ name: String) -> String {
        let components = SearchText.artistComponents(name)
        return components.first ?? ""
    }
}
