import Foundation

/// Removes repeats inside one result section without touching other sections.
///
/// Different providers spell the same recording differently ("Song (Remastered
/// 2011)" vs "Song"). This type groups by a normalised identity and keeps the
/// best-scored member of each group, preferring an exact, non-decorated title.
enum SKRSectionDeduplicator {
    struct Entry: Equatable, Sendable {
        var id: String
        var title: String
        var artist: String
        var score: Double
        /// Set when the caller already knows two entries are the same recording.
        var identity: String?
    }

    static func deduplicate(_ entries: [Entry]) -> [Entry] {
        var best: [String: Entry] = [:]
        var order: [String] = []
        for entry in entries {
            let key = entry.identity ?? defaultIdentity(entry)
            if let existing = best[key] {
                if beats(entry, existing) { best[key] = entry }
            } else {
                best[key] = entry
                order.append(key)
            }
        }
        return order.compactMap { best[$0] }
    }

    private static func beats(_ candidate: Entry, _ existing: Entry) -> Bool {
        if candidate.score != existing.score { return candidate.score > existing.score }
        let candidateExact = !isDecorated(candidate.title)
        let existingExact = !isDecorated(existing.title)
        if candidateExact != existingExact { return candidateExact }
        return candidate.id < existing.id
    }

    static func defaultIdentity(_ entry: Entry) -> String {
        normalise(entry.artist) + "\u{1F}" + normalise(entry.title)
    }

    /// Lowercased, bracketed suffixes dropped, punctuation removed.
    static func normalise(_ text: String) -> String {
        var value = text.lowercased()
        for pattern in ["\\s*[（(\\[].*?[)）\\]]", "\\s*-\\s*remaster.*$", "\\s*-\\s*remastered.*$"] {
            value = value.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        let allowed = value.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == " " }
        return String(allowed.map(Character.init)).trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: " +", with: " ", options: .regularExpression)
    }

    static func isDecorated(_ title: String) -> Bool {
        title.range(of: "(?i)(remaster|deluxe|explicit|feat\\.|version)", options: .regularExpression) != nil
    }
}
