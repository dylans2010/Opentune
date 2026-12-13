import Foundation

/// Instrument words a query may name, used to steer instrumental results.
struct SKQInstrumentVocabulary: Sendable {
    static let instruments: [String] = [
        "piano", "guitar", "acoustic guitar", "electric guitar", "bass", "drums",
        "violin", "cello", "viola", "saxophone", "sax", "trumpet", "trombone",
        "flute", "clarinet", "harp", "organ", "synth", "synthesizer", "keyboard",
        "ukulele", "banjo", "mandolin", "harmonica", "accordion", "sitar",
        "tabla", "djembe", "conga", "bongos", "strings", "brass", "choir", "808"
    ]

    /// Instruments named in the text, longest match first so "acoustic
    /// guitar" wins over "guitar".
    func instruments(in text: String) -> [String] {
        let lower = text.lowercased()
        let sorted = Self.instruments.sorted { $0.count > $1.count }
        var found: [String] = []
        var working = lower
        for instrument in sorted where working.contains(instrument) {
            found.append(instrument)
            working = working.replacingOccurrences(of: instrument, with: " ")
        }
        return found
    }

    /// True when the query asks for a performance by instrument.
    func isInstrumentalRequest(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("instrumental") || lower.contains("no vocals") || !instruments(in: text).isEmpty
    }

    /// Text with instrument words removed.
    func stripped(_ text: String) -> String {
        var working = text
        for instrument in instruments(in: text) {
            if let range = working.range(of: instrument, options: .caseInsensitive) {
                working.replaceSubrange(range, with: " ")
            }
        }
        return working
            .split(whereSeparator: { $0 == " " })
            .joined(separator: " ")
    }
}
