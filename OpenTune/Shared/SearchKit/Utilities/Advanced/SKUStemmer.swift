import Foundation

/// Conservative English suffix stripping. Only plural and progressive endings
/// are removed so short words are not mangled; the stem is used for matching,
/// never for display.
enum SKUStemmer {
    static func stem(_ word: String) -> String {
        let lowered = word.lowercased()
        guard lowered.count > 3 else { return lowered }

        if lowered.hasSuffix("ies"), lowered.count > 4 {
            return String(lowered.dropLast(3)) + "y"
        }
        if lowered.hasSuffix("sses") {
            return String(lowered.dropLast(2))
        }
        if lowered.hasSuffix("ing"), lowered.count > 5 {
            var base = String(lowered.dropLast(3))
            if let last = base.last, last == base.dropLast().last {
                base.removeLast()
            }
            return base
        }
        if lowered.hasSuffix("ed"), lowered.count > 4 {
            return String(lowered.dropLast(2))
        }
        if lowered.hasSuffix("es"), lowered.count > 4,
           lowered.hasSuffix("ches") || lowered.hasSuffix("shes") || lowered.hasSuffix("xes") {
            return String(lowered.dropLast(2))
        }
        if lowered.hasSuffix("s"), !lowered.hasSuffix("ss"), lowered.count > 3 {
            return String(lowered.dropLast())
        }
        return lowered
    }

    static func stems(_ tokens: [String]) -> [String] {
        tokens.map(stem)
    }

    /// True when two words share a stem.
    static func matches(_ lhs: String, _ rhs: String) -> Bool {
        stem(lhs) == stem(rhs)
    }
}
