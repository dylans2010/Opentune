import Foundation

enum SearchText {
    private static let apostrophes: Set<Character> = ["'", "\u{2019}", "\u{2018}", "\u{02BC}", "`", "\u{00B4}"]
    private static let doubleQuotes: Set<Character> = ["\"", "\u{201C}", "\u{201D}", "\u{201E}", "\u{00AB}", "\u{00BB}"]

    static func collapseWhitespace(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        var pendingSpace = false
        for character in text {
            if character.isWhitespace || character.isNewline {
                pendingSpace = !result.isEmpty
            } else {
                if pendingSpace { result.append(" ") }
                pendingSpace = false
                result.append(character)
            }
        }
        return result
    }

    static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).lowercased()
    }

    static func exactKey(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        for character in folded(text) {
            if apostrophes.contains(character) {
                result.append("'")
            } else if doubleQuotes.contains(character) {
                result.append("\"")
            } else {
                result.append(character)
            }
        }
        return collapseWhitespace(result)
    }

    static func normalizedKey(_ text: String) -> String {
        let characters = Array(folded(text))
        var result = ""
        result.reserveCapacity(characters.count)
        for (index, character) in characters.enumerated() {
            if character.isLetter || character.isNumber {
                result.append(character)
                continue
            }
            if apostrophes.contains(character) { continue }
            let previous = index > 0 ? characters[index - 1] : " "
            let next = index + 1 < characters.count ? characters[index + 1] : " "
            let insideWord = (previous.isLetter || previous.isNumber) && (next.isLetter || next.isNumber)
            switch character {
            case "&":
                result.append(" and ")
            case "$" where previous.isLetter || next.isLetter:
                result.append("s")
            case "!" where insideWord:
                result.append("i")
            case "." where previous.isLetter && (next.isLetter || next == " ") && isAcronymDot(characters, at: index):
                continue
            default:
                result.append(" ")
            }
        }
        return collapseWhitespace(result)
    }

    private static func isAcronymDot(_ characters: [Character], at index: Int) -> Bool {
        guard index >= 1 else { return false }
        let hasSingleLetterBefore = index == 1 || !(characters[index - 2].isLetter || characters[index - 2].isNumber)
        return hasSingleLetterBefore
    }

    static func compactKey(_ text: String) -> String {
        normalizedKey(text).filter { $0 != " " }
    }

    static func tokens(_ text: String) -> [String] {
        normalizedKey(text).split(separator: " ").map(String.init)
    }

    static func tokens(ofNormalized normalized: String) -> [String] {
        normalized.split(separator: " ").map(String.init)
    }

    static func collapsingRepeats(_ text: String, maxRun: Int = 2) -> String {
        var result = ""
        var last: Character?
        var run = 0
        for character in text {
            if character == last {
                run += 1
            } else {
                last = character
                run = 1
            }
            if run <= maxRun || !character.isLetter { result.append(character) }
        }
        return result
    }

    static func latinized(_ text: String) -> String? {
        guard text.unicodeScalars.contains(where: { $0.value > 0x024F && $0.properties.isAlphabetic }) else { return nil }
        guard let latin = text.applyingTransform(.toLatin, reverse: false) else { return nil }
        let key = normalizedKey(latin)
        return key.isEmpty || key == normalizedKey(text) ? nil : key
    }

    static func artistComponents(_ text: String) -> [String] {
        let whole = normalizedKey(text)
        guard !whole.isEmpty else { return [] }
        var components: [String] = [whole]
        let separators = [",", "&", " x ", " X ", " feat. ", " feat ", " ft. ", " ft ", " featuring ", " with ", ";", " / "]
        var pieces = [text]
        for separator in separators {
            pieces = pieces.flatMap { $0.components(separatedBy: separator) }
        }
        if pieces.count > 1 {
            for piece in pieces {
                let key = normalizedKey(piece)
                if !key.isEmpty, !components.contains(key) { components.append(key) }
            }
        }
        return components
    }

    static func containsTokenSequence(_ needle: [String], in haystack: [String]) -> Bool {
        guard !needle.isEmpty, needle.count <= haystack.count else { return false }
        for start in 0...(haystack.count - needle.count) where Array(haystack[start..<(start + needle.count)]) == needle {
            return true
        }
        return false
    }
}

struct SearchVersionSignature: Hashable, Sendable {
    var baseTitle: String
    var tags: Set<String>
    var featuredArtists: [String]
}

enum SearchVersionParser {
    private static let tagKeywords: [(keyword: String, tag: String)] = [
        ("live", "live"), ("remix", "remix"), ("rmx", "remix"), ("acoustic", "acoustic"), ("unplugged", "acoustic"),
        ("remaster", "remaster"), ("remastered", "remaster"), ("instrumental", "instrumental"), ("karaoke", "karaoke"),
        ("demo", "demo"), ("clean", "clean"), ("explicit", "explicit"), ("sped up", "spedup"), ("slowed", "slowed"),
        ("reverb", "reverb"), ("cover", "cover"), ("radio edit", "radioedit"), ("edit", "edit"), ("extended", "extended"),
        ("mono", "mono"), ("stereo", "stereo"), ("version", "version"), ("mix", "mix"), ("deluxe", "deluxe"),
        ("anniversary", "anniversary"), ("re recorded", "rerecorded"), ("rerecorded", "rerecorded"),
        ("stripped", "acoustic"), ("orchestral", "orchestral"), ("a cappella", "acapella"), ("acapella", "acapella"),
        ("session", "session"), ("nightcore", "nightcore"), ("8d", "8d"), ("bonus", "bonus")
    ]
    private static let featureMarkers = ["feat ", "ft ", "featuring ", "with "]

    static func signature(for title: String) -> SearchVersionSignature {
        var base = ""
        var segments: [String] = []
        var depth = 0
        var current = ""
        for character in title {
            if character == "(" || character == "[" {
                if depth == 0 { current = "" } else { current.append(character) }
                depth += 1
            } else if (character == ")" || character == "]"), depth > 0 {
                depth -= 1
                if depth == 0 { segments.append(current) } else { current.append(character) }
            } else if depth > 0 {
                current.append(character)
            } else {
                base.append(character)
            }
        }
        if depth > 0 { segments.append(current) }
        if let dash = base.range(of: " - ", options: .backwards) {
            let suffix = String(base[dash.upperBound...])
            if !tags(in: SearchText.normalizedKey(suffix)).isEmpty || isFeature(SearchText.normalizedKey(suffix)) {
                segments.append(suffix)
                base = String(base[..<dash.lowerBound])
            }
        }
        var normalizedBase = SearchText.normalizedKey(base)
        var collectedTags = Set<String>()
        var featured: [String] = []
        for marker in featureMarkers {
            if let range = normalizedBase.range(of: " " + marker) {
                featured.append(contentsOf: SearchText.artistComponents(String(normalizedBase[range.upperBound...])))
                normalizedBase = String(normalizedBase[..<range.lowerBound])
                break
            }
        }
        for segment in segments {
            let key = SearchText.normalizedKey(segment)
            guard !key.isEmpty else { continue }
            if isFeature(key) {
                let names = featureMarkers.reduce(key) { text, marker in
                    text.hasPrefix(marker) ? String(text.dropFirst(marker.count)) : text
                }
                featured.append(contentsOf: SearchText.artistComponents(names))
                continue
            }
            let found = tags(in: key)
            if found.isEmpty {
                normalizedBase += " " + key
            } else {
                collectedTags.formUnion(found)
                let year = key.split(separator: " ").first { $0.count == 4 && Int($0) != nil }
                if let year, found.contains("remaster") || found.contains("live") { collectedTags.insert("y" + year) }
            }
        }
        return SearchVersionSignature(
            baseTitle: SearchText.collapseWhitespace(normalizedBase),
            tags: collectedTags,
            featuredArtists: featured
        )
    }

    private static func isFeature(_ normalizedSegment: String) -> Bool {
        featureMarkers.contains { normalizedSegment.hasPrefix($0) }
    }

    private static func tags(in normalizedSegment: String) -> Set<String> {
        let padded = " " + normalizedSegment + " "
        var found = Set<String>()
        for entry in tagKeywords where padded.contains(" " + entry.keyword + " ") {
            found.insert(entry.tag)
        }
        return found
    }
}
