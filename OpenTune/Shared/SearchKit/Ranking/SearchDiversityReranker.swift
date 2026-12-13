import Foundation

/// Maximal-marginal-relevance style diversity re-ranker.
///
/// Pure relevance ordering front-loads one artist's catalogue on broad
/// queries; this applies a diminishing multiplicative penalty to every
/// additional result sharing an artist (and a smaller one for a shared
/// album) inside a top window, then re-sorts deterministically.
struct SearchDiversityReranker: Sendable {
    /// Window of top results where diversity is enforced.
    var window = 16
    /// Multiplicative penalty per extra result sharing an artist.
    var artistPenalty = 0.85
    /// Multiplicative penalty per extra result sharing an album.
    var albumPenalty = 0.95

    init() {}

    func rerank(_ ranked: [SearchRankedResult]) -> [SearchRankedResult] {
        guard ranked.count > 2 else { return ranked }
        let width = min(window, ranked.count)
        let tail = ranked.dropFirst(width)
        var artistCount: [String: Int] = [:]
        var albumCount: [String: Int] = [:]
        var adjusted: [(index: Int, result: SearchRankedResult, score: Double)] = []
        adjusted.reserveCapacity(width)
        for index in 0..<width {
            let result = ranked[index]
            let artist = SearchText.normalizedKey(result.entity.artistName)
            let album = SearchText.normalizedKey(result.entity.albumName ?? "")
            let seenArtist = artist.isEmpty ? 0 : (artistCount[artist] ?? 0)
            let seenAlbum = album.isEmpty ? 0 : (albumCount[album] ?? 0)
            let factor = pow(artistPenalty, Double(seenArtist)) * pow(albumPenalty, Double(seenAlbum))
            adjusted.append((index, result, SearchRankingOrder.score(result) * factor))
            if !artist.isEmpty { artistCount[artist] = seenArtist + 1 }
            if !album.isEmpty { albumCount[album] = seenAlbum + 1 }
        }
        // Stable re-sort: original index breaks score ties so the
        // permutation stays bounded and deterministic.
        adjusted.sort { lhs, rhs in
            lhs.score == rhs.score ? lhs.index < rhs.index : lhs.score > rhs.score
        }
        var output = adjusted.map { $0.result }
        output.append(contentsOf: tail)
        return output
    }
}
