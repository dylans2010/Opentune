import Foundation

/// Builds the secondary sort key used when a provider order is not enough.
///
/// Search has a "type:" operator and a natural sort choice in the UI. Both
/// need the same key: title, artist, year or duration, in a form that compares
/// cheaply and predictably. This type produces that key and exposes the labels.
enum SKRSortKeyBuilder {
    enum Field: String, CaseIterable, Sendable {
        case relevance, title, artist, album, year, duration, added
    }

    struct Attributes: Equatable, Sendable {
        var title: String
        var artist: String
        var album: String
        var year: Int?
        var durationSeconds: Double?
        var addedAt: Date?
    }

    /// A `String` key that sorts with a plain `<`. Numbers are zero-padded so
    /// lexical comparison matches numeric comparison.
    static func key(for attributes: Attributes, field: Field) -> String {
        switch field {
        case .relevance:
            return ""
        case .title:
            return folded(attributes.title)
        case .artist:
            return folded(attributes.artist) + "\u{1F}" + folded(attributes.title)
        case .album:
            return folded(attributes.album) + "\u{1F}" + folded(attributes.title)
        case .year:
            return String(format: "%05d", attributes.year ?? 0) + "\u{1F}" + folded(attributes.title)
        case .duration:
            return String(format: "%07d", Int(attributes.durationSeconds ?? 0)) + "\u{1F}" + folded(attributes.title)
        case .added:
            let stamp = attributes.addedAt.map { Int($0.timeIntervalSince1970) } ?? 0
            return String(format: "%012d", stamp) + "\u{1F}" + folded(attributes.title)
        }
    }

    /// Diacritic- and case-insensitive fold, so "Björk" and "bjork" sort
    /// together.
    static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Display label for a field, matching the operator spelling.
    static func label(for field: Field) -> String {
        switch field {
        case .relevance: return "Relevance"
        case .title: return "Title"
        case .artist: return "Artist"
        case .album: return "Album"
        case .year: return "Year"
        case .duration: return "Duration"
        case .added: return "Recently added"
        }
    }
}
