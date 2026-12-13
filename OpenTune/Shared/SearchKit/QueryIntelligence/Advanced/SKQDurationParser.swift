import Foundation

/// Parses durations typed in a query: "3:45", "1:02:10", "3m45s", "90 sec",
/// "1h 2m". Returns seconds, or nil when the text holds no duration.
struct SKQDurationParser: Sendable {
    func seconds(in text: String) -> Int? {
        let lower = text.lowercased()
        if let colon = colonDuration(in: lower) { return colon }
        if let unit = unitDuration(in: lower) { return unit }
        return nil
    }

    /// True when the query is only a duration, e.g. "3:45".
    func isDurationOnly(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let seconds = seconds(in: trimmed) else { return false }
        let remainder = trimmed.filter { $0.isLetter }
        return seconds > 0 && remainder.count <= 3
    }

    private func colonDuration(in text: String) -> Int? {
        let parts = text.split(whereSeparator: { $0 == ":" })
        guard parts.count == 2 || parts.count == 3 else { return nil }
        let values = parts.compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard values.count == parts.count else { return nil }
        if values.count == 2 {
            return values[0] * 60 + values[1]
        }
        return values[0] * 3600 + values[1] * 60 + values[2]
    }

    private func unitDuration(in text: String) -> Int? {
        var total = 0
        var found = false
        var number = ""
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            if character.isNumber {
                number.append(character)
                index = text.index(after: index)
                continue
            }
            if !number.isEmpty, let value = Int(number) {
                let rest = text[index...]
                if rest.hasPrefix("h") || rest.hasPrefix("hr") || rest.hasPrefix("hour") {
                    total += value * 3600
                    found = true
                    number = ""
                } else if rest.hasPrefix("m") || rest.hasPrefix("min") {
                    total += value * 60
                    found = true
                    number = ""
                } else if rest.hasPrefix("s") || rest.hasPrefix("sec") {
                    total += value
                    found = true
                    number = ""
                }
            }
            if !character.isLetter { number = "" }
            index = text.index(after: index)
        }
        return found ? total : nil
    }
}
