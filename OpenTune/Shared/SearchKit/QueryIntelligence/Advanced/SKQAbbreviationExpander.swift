import Foundation

/// Expands shorthand notation listeners type into full words: "w/" →
/// "with", "vol." → "volume", "pt." → "part".
struct SKQAbbreviationExpander: Sendable {
    private static let table: [String: String] = [
        "w/": "with",
        "w/o": "without",
        "b/w": "between",
        "vol.": "volume",
        "vol": "volume",
        "pt.": "part",
        "pt": "part",
        "feat.": "feat",
        "prod.": "produced by",
        "prod": "produced by",
        "remix": "remix",
        "inst.": "instrumental",
        "orig.": "original",
        "acc.": "acoustic",
        "s/t": "soundtrack",
        "ost": "soundtrack",
        "rmx": "remix",
        "&": "and"
    ]

    /// Text with shorthand expanded.
    func expand(_ text: String) -> String {
        var result = text
        for (short, long) in Self.table {
            if short == "&" {
                result = result.replacingOccurrences(of: " & ", with: " and ")
                continue
            }
            result = result.replacingOccurrences(
                of: short,
                with: long,
                options: [.caseInsensitive]
            )
        }
        return result
            .split(whereSeparator: { $0 == " " })
            .joined(separator: " ")
    }

    /// True when the text holds shorthand worth expanding.
    func canExpand(_ text: String) -> Bool {
        let lower = text.lowercased()
        return Self.table.keys.contains { key in
            key != "&" && lower.contains(key)
        }
    }

    /// The abbreviation → word pairs present in the text.
    func matchedAbbreviations(in text: String) -> [String] {
        let lower = text.lowercased()
        return Self.table.keys.filter { $0 != "&" && lower.contains($0) }.sorted()
    }
}
