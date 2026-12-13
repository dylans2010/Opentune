import Foundation

/// A recording variant a query may name.
enum SKQVariantTag: String, Hashable, Sendable, CaseIterable {
    case remix
    case live
    case acoustic
    case instrumental
    case demo
    case remaster
    case radioEdit
    case extended
    case slowed
    case spedUp
    case cover
    case karaoke
    case clean
    case explicit
}

/// Finds variant words in a query so results can be filtered to (or away
/// from) that recording, and strips them before title matching.
struct SKQVariantTagger: Sendable {
    private static let table: [(tag: SKQVariantTag, words: [String])] = [
        (.remix, ["remix", "rmx", "mix"]),
        (.live, ["live", "concert", "session"]),
        (.acoustic, ["acoustic", "unplugged"]),
        (.instrumental, ["instrumental", "inst", "beat"]),
        (.demo, ["demo"]),
        (.remaster, ["remaster", "remastered", "anniversary"]),
        (.radioEdit, ["radio", "edit", "short"]),
        (.extended, ["extended", "long"]),
        (.slowed, ["slowed", "reverb"]),
        (.spedUp, ["sped", "speedup", "nightcore"]),
        (.cover, ["cover", "tribute"]),
        (.karaoke, ["karaoke", "backing"]),
        (.clean, ["clean", "censored"]),
        (.explicit, ["explicit", "uncensored"])
    ]

    struct Result: Hashable, Sendable {
        var tags: Set<SKQVariantTag>
        /// Query text with the variant words removed.
        var stripped: String
    }

    func tag(_ text: String) -> Result {
        let words = text.lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
        let wordSet = Set(words)
        var tags: Set<SKQVariantTag> = []
        var removed: Set<String> = []
        for entry in Self.table where !wordSet.isDisjoint(with: entry.words) {
            tags.insert(entry.tag)
            removed.formUnion(entry.words)
        }
        let stripped = text
            .split(whereSeparator: { $0 == " " || $0 == "\t" })
            .filter { token in
                let key = token.lowercased().trimmingCharacters(in: .punctuationCharacters)
                return !removed.contains(key)
            }
            .joined(separator: " ")
        return Result(tags: tags, stripped: stripped)
    }

    /// True when two queries ask for the same variant set.
    func agrees(_ first: String, _ second: String) -> Bool {
        tag(first).tags == tag(second).tags
    }
}
