import Foundation

/// Name normalisation and artist-credit analysis shared by every MIE stage.
/// Matching is deliberately conservative: a wrong "verified" credit is worse
/// than a rejection, so fuzzy matching is limited to safe equivalences
/// (diacritics, case, punctuation, leading "The ", feat suffixes).
public enum MIENameMatcher {
    /// Canonical comparison form: folded, lowercase, punctuation-free, no leading "the".
    public static func normalize(_ name: String) -> String {
        var text = name.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
            .lowercased()
        // Drop parenthesised/bracketed qualifiers and featured-artist tails.
        if let range = text.range(of: #"[(\[].*?[)\]]"#, options: .regularExpression) {
            text.removeSubrange(range)
        }
        for marker in [" feat.", " feat ", " featuring ", " ft.", " ft ", " - ", " – ", " — "] {
            if let range = text.range(of: marker) {
                text = String(text[..<range.lowerBound])
                break
            }
        }
        let scalars = text.unicodeScalars.map { scalar -> String in
            CharacterSet.letters.contains(scalar) || CharacterSet.decimalDigits.contains(scalar) ? String(scalar) : " "
        }
        var result = scalars.joined().split(whereSeparator: { $0 == " " }).joined(separator: " ")
        if result.hasPrefix("the ") { result.removeFirst(4) }
        return result
    }

    /// Splits an artist credit string ("Drake, Future" / "A & B" / "A x B") into names.
    public static func splitCreditNames(_ credit: String) -> [String] {
        var names: [String] = []
        var current = ""
        let separators: Set<Character> = [",", "&", ";", "/"]
        let chars = Array(credit)
        var index = 0
        while index < chars.count {
            let ch = chars[index]
            if separators.contains(ch) {
                let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { names.append(trimmed) }
                current = ""
                index += 1
                continue
            }
            // "A x B" only when surrounded by spaces.
            if (ch == "x" || ch == "X"), index > 0, index + 1 < chars.count,
               chars[index - 1] == " ", chars[index + 1] == " " {
                let trimmed = current.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty { names.append(trimmed) }
                current = ""
                index += 1
                continue
            }
            current.append(ch)
            index += 1
        }
        let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { names.append(trimmed) }
        return names
    }

    /// True when two artist names refer to the same act. Requires exact
    /// normalised equality or a resolved-browseId match handled by callers.
    public static func namesMatch(_ a: String, _ b: String) -> Bool {
        let na = normalize(a)
        let nb = normalize(b)
        guard !na.isEmpty, !nb.isEmpty else { return false }
        if na == nb { return true }
        // Stage-name equivalence: "weeknd" vs "the weeknd" is handled by
        // leading-"the" stripping; longer containment is NOT accepted because
        // "Drake" must never match "Drake Bell".
        return false
    }

    /// True when `name` appears inside a possibly compound credit string.
    public static func creditContains(_ credit: String, name: String) -> Bool {
        splitCreditNames(credit).contains { namesMatch($0, name) }
    }

    /// Position of an artist inside a song's performance credits.
    public struct CreditAnalysis: Hashable, Sendable {
        /// All credited performer names.
        public var all: [String]
        /// Names parsed as featured performers (from "feat." in the title or
        /// resolved watch credits that are not the primary act).
        public var featured: [String]
        /// Names that are not featured — primary and co-primary performers.
        public var primary: [String]

        public init(all: [String], featured: [String], primary: [String]) {
            self.all = all
            self.featured = featured
            self.primary = primary
        }

        public var isEmpty: Bool { all.isEmpty }
        public var count: Int { all.count }
    }

    /// Analyses a song's verified performance credits. Sources, in order of
    /// authority: resolved watch-page credits (`SongArtistCredits`), the
    /// song's own artist field, and featured names parsed from the title.
    public static func analyze(_ song: Song) -> CreditAnalysis {
        var all: [String] = []
        var seen = Set<String>()
        func add(_ name: String) {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            let key = normalize(trimmed)
            guard !key.isEmpty, seen.insert(key).inserted else { return }
            all.append(trimmed)
        }

        let resolved = song.creditedArtists
        for credit in resolved { add(credit.name) }
        if resolved.isEmpty {
            for part in splitCreditNames(song.artist) { add(part) }
        }

        var featured: [String] = []
        var featuredSeen = Set<String>()
        for name in song.featuredArtistNames {
            let key = normalize(name)
            guard !key.isEmpty, featuredSeen.insert(key).inserted else { continue }
            featured.append(name)
            add(name)
        }

        let featuredKeys = Set(featured.map { normalize($0) })
        let primary = all.filter { !featuredKeys.contains(normalize($0)) }
        return CreditAnalysis(all: all, featured: featured, primary: primary)
    }

    /// Position of `artistName` within the analysis.
    public static func position(of artistName: String, in analysis: CreditAnalysis, browseId: String? = nil) -> MIECreditPosition? {
        if let browseId, !browseId.isEmpty {
            // Browse-id matching is handled by callers that hold resolved credits.
        }
        if analysis.featured.contains(where: { namesMatch($0, artistName) }) { return .featured }
        if analysis.primary.contains(where: { namesMatch($0, artistName) }) { return .primary }
        return nil
    }

    /// Whether the artist appears anywhere in the credits.
    public static func appears(_ artistName: String, in analysis: CreditAnalysis, browseId: String? = nil) -> Bool {
        position(of: artistName, in: analysis, browseId: browseId) != nil
    }
}
