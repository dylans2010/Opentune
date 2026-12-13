import Foundation

/// Classifies a whole result list into a confidence band.
///
/// The UI uses the band to decide how loudly to present a list: a "clear"
/// list shows the Top Result, a "thin" list shows a suggestion to refine, and
/// an "ambiguous" list offers disambiguation chips instead of one answer.
enum SKRConfidenceBandClassifier {
    enum Band: String, Sendable {
        case clear, confident, ambiguous, thin, empty
    }

    struct Assessment: Equatable, Sendable {
        var band: Band
        var margin: Double
        var topScore: Double
        var runnerUpScore: Double
        var reason: String
    }

    static func classify(_ scores: [Double]) -> Assessment {
        guard let top = scores.first else {
            return Assessment(band: .empty, margin: 0, topScore: 0, runnerUpScore: 0, reason: "no candidates")
        }
        let runnerUp = scores.count > 1 ? scores[1] : 0
        let margin = top - runnerUp

        if scores.count == 1 {
            let band: Band = top >= 0.45 ? .clear : .thin
            return Assessment(band: band, margin: top, topScore: top, runnerUpScore: 0, reason: "single candidate")
        }
        if top < 0.2 {
            return Assessment(band: .thin, margin: margin, topScore: top, runnerUpScore: runnerUp, reason: "weak top score")
        }
        if margin >= 0.18 && top >= 0.6 {
            return Assessment(band: .clear, margin: margin, topScore: top, runnerUpScore: runnerUp, reason: "clear leader")
        }
        if margin >= 0.06 {
            return Assessment(band: .confident, margin: margin, topScore: top, runnerUpScore: runnerUp, reason: "leader ahead")
        }
        return Assessment(band: .ambiguous, margin: margin, topScore: top, runnerUpScore: runnerUp, reason: "near tie at the top")
    }

    /// A short, user-facing hint for the band. Empty when nothing is needed.
    static func hint(for band: Band) -> String {
        switch band {
        case .clear, .confident: return ""
        case .ambiguous: return "Several close matches"
        case .thin: return "Try a longer query"
        case .empty: return "No matches"
        }
    }
}
