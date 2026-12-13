import Foundation

/// The writing system of one run of characters.
enum SKQScriptClass: String, Hashable, Sendable, CaseIterable {
    case latin
    case han
    case kana
    case hangul
    case cyrillic
    case arabic
    case greek
    case hebrew
    case thai
    case other
}

/// A contiguous run of characters in one script.
struct SKQScriptRun: Hashable, Sendable {
    var script: SKQScriptClass
    var text: String
}

/// Splits mixed text into per-script runs, which is how CJK text without
/// spaces is turned into candidate segments ("宇多田ヒカル song" → two runs).
struct SKQScriptSegmenter: Sendable {
    func classify(_ scalar: Unicode.Scalar) -> SKQScriptClass {
        let value = scalar.value
        switch value {
        case 0x3040...0x309F: return .kana
        case 0x30A0...0x30FF, 0x31F0...0x31FF: return .kana
        case 0x4E00...0x9FFF, 0x3400...0x4DBF: return .han
        case 0xAC00...0xD7AF, 0x1100...0x11FF, 0x3130...0x318F: return .hangul
        case 0x0400...0x04FF, 0x0500...0x052F: return .cyrillic
        case 0x0600...0x06FF, 0x0750...0x077F, 0x08A0...0x08FF: return .arabic
        case 0x0370...0x03FF, 0x1F00...0x1FFF: return .greek
        case 0x0590...0x05FF: return .hebrew
        case 0x0E00...0x0E7F: return .thai
        default:
            if scalar.properties.isAlphabetic {
                return value < 0x0250 ? .latin : .other
            }
            return .other
        }
    }

    func runs(of text: String) -> [SKQScriptRun] {
        var result: [SKQScriptRun] = []
        var current: SKQScriptClass?
        var buffer = ""
        for character in text {
            let script: SKQScriptClass
            if let scalar = character.unicodeScalars.first, character.unicodeScalars.count == 1 {
                script = classify(scalar)
            } else {
                script = current ?? .other
            }
            let effective = script == .other ? (current ?? .other) : script
            if effective != current {
                if !buffer.isEmpty, let previous = current {
                    result.append(SKQScriptRun(script: previous, text: buffer))
                }
                buffer = ""
                current = effective
            }
            buffer.append(character)
        }
        if !buffer.isEmpty, let previous = current {
            result.append(SKQScriptRun(script: previous, text: buffer))
        }
        return result
    }

    /// Word-like segments: script runs, further split on spaces.
    func segments(of text: String) -> [String] {
        runs(of: text)
            .filter { $0.script != .other }
            .flatMap { run in
                run.text.split(whereSeparator: { $0 == " " || $0 == "\u{3000}" }).map(String.init)
            }
    }
}
