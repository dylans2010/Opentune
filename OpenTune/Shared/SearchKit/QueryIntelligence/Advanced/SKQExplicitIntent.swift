import Foundation

/// What a query says about explicit content.
enum SKQExplicitPreference: String, Hashable, Sendable {
    case explicitOnly
    case cleanOnly
    case any
}

/// Reads explicit/clean wording and returns the content preference plus the
/// query without that wording.
struct SKQExplicitIntent: Sendable {
    private static let explicitWords: Set<String> = ["explicit", "uncensored", "dirty", "parental"]
    private static let cleanWords: Set<String> = ["clean", "censored", "radio", "family", "kid"]

    struct Result: Hashable, Sendable {
        var preference: SKQExplicitPreference
        var stripped: String
    }

    func intent(for text: String) -> Result {
        let words = text.lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
        let set = Set(words)
        let wantsExplicit = !set.isDisjoint(with: Self.explicitWords)
        let wantsClean = !set.isDisjoint(with: Self.cleanWords)
        let preference: SKQExplicitPreference
        if wantsExplicit && !wantsClean {
            preference = .explicitOnly
        } else if wantsClean && !wantsExplicit {
            preference = .cleanOnly
        } else {
            preference = .any
        }
        let removed = wantsExplicit ? Self.explicitWords : Self.cleanWords
        let stripped = text
            .split(whereSeparator: { $0 == " " })
            .filter { !removed.contains($0.lowercased().trimmingCharacters(in: .punctuationCharacters)) }
            .joined(separator: " ")
        return Result(preference: preference, stripped: stripped)
    }

    /// Whether a candidate with the given explicit flag passes the preference.
    func allows(explicit: Bool, preference: SKQExplicitPreference) -> Bool {
        switch preference {
        case .explicitOnly: return explicit
        case .cleanOnly: return !explicit
        case .any: return true
        }
    }
}
