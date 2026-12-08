import Foundation

public extension Song {
    private static let featuredPattern = try! NSRegularExpression(
        pattern: #"(?:[(\[]\s*|\s[-–—]\s|\s)(?:feat\.?|ft\.?|featuring)\s+([^)\]]+)"#,
        options: [.caseInsensitive]
    )
    private static let nameSeparators = try! NSRegularExpression(pattern: #"\s*(?:,|&|\band\b|\bx\b|;|/)\s*"#, options: [.caseInsensitive])

    var featuredArtistNames: [String] {
        guard title.range(of: "feat", options: .caseInsensitive) != nil || title.range(of: "ft.", options: .caseInsensitive) != nil
            || title.range(of: " ft ", options: .caseInsensitive) != nil else { return [] }
        let text = title as NSString
        guard let match = Self.featuredPattern.firstMatch(in: title, range: NSRange(location: 0, length: text.length)),
              match.numberOfRanges > 1 else { return [] }
        let credit = text.substring(with: match.range(at: 1))
        let separated = Self.nameSeparators.stringByReplacingMatches(
            in: credit, range: NSRange(location: 0, length: (credit as NSString).length), withTemplate: "\u{1F}"
        )
        var seen = Set<String>()
        return separated.components(separatedBy: "\u{1F}")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    var creditedArtists: [SongArtistCredit] {
        var credits = SongArtistCredits.shared.credits(for: videoId)
        if credits.isEmpty, !artist.isEmpty {
            credits = [SongArtistCredit(name: artist, browseId: artistId)]
        }
        let known = credits.map { $0.name.lowercased() }.joined(separator: "\u{1F}")
        for name in featuredArtistNames where !known.contains(name.lowercased()) {
            credits.append(SongArtistCredit(name: name))
        }
        return credits
    }

    var artistLine: String {
        let artist = SongArtistCredits.shared.line(for: videoId) ?? self.artist
        let featured = featuredArtistNames
        guard !featured.isEmpty else { return artist }
        let credited = artist.lowercased()
        let missing = featured.filter { !credited.contains($0.lowercased()) }
        guard !missing.isEmpty else { return artist }
        return artist.isEmpty ? missing.joined(separator: ", ") : ([artist] + missing).joined(separator: ", ")
    }
}
