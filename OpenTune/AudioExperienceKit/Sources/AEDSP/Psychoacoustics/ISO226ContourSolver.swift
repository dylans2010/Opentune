import AEFoundation
import CAEDSP
import Foundation

// MARK: - Contour

/// An equal-loudness compensation contour.
public struct AEISO226Contour: Sendable, Hashable {
    public var phonLevel: Double
    public var frequencies: [Double]
    public var gainsDB: [Double]
    public var maximumBoostDB: Double

    public init(phonLevel: Double, frequencies: [Double], gainsDB: [Double], maximumBoostDB: Double) {
        self.phonLevel = phonLevel
        self.frequencies = frequencies
        self.gainsDB = gainsDB
        self.maximumBoostDB = maximumBoostDB
    }

    public var summary: String {
        String(format: "ISO 226 @ %.0f phon · max +%.1f dB", phonLevel, gainsDB.max() ?? 0)
    }
}

/// Produces ISO 226:2023-based compensation for low playback levels.
///
/// This is a perceptual loudness contour, not dynamic-range compression and not a hearing aid.
public enum ISO226ContourSolver {

    public static let octaveFrequencies: [Double] = [
        31.5, 63, 125, 250, 500, 1_000, 2_000, 4_000, 8_000, 12_500,
    ]

    public static func contour(
        phonLevel: Double,
        maximumBoostDB: Double = 8,
        frequencies: [Double] = octaveFrequencies
    ) -> AEISO226Contour {
        let phon = min(max(phonLevel, 20), 100)
        let gains = frequencies.map { frequency in
            ae_iso226_compensation_db(frequency, phon)
        }
        let clamped = gains.map { min(max($0, -6), abs(maximumBoostDB)) }
        return AEISO226Contour(
            phonLevel: phon,
            frequencies: frequencies,
            gainsDB: clamped,
            maximumBoostDB: abs(maximumBoostDB)
        )
    }

    /// Approximates the contour with a low shelf, a presence band and a high shelf.
    ///
    /// The fit is intentionally coarse and is labelled as approximate in the UI; the exact contour
    /// above is used for diagnostics.
    public static func approximationBands(contour: AEISO226Contour) -> [AEEQBand] {
        func gain(at frequency: Double) -> Double {
            guard let index = contour.frequencies.firstIndex(where: { $0 >= frequency }) else {
                return contour.gainsDB.last ?? 0
            }
            return contour.gainsDB[index]
        }
        let low = gain(at: 63)
        let middle = gain(at: 1_000)
        let high = gain(at: 8_000)
        return [
            AEEQBand(type: .lowShelf, frequency: 110, gainDB: low, q: 0.7),
            AEEQBand(type: .peaking, frequency: 2_500, gainDB: middle, q: 0.8),
            AEEQBand(type: .highShelf, frequency: 7_000, gainDB: high, q: 0.7),
        ]
    }

    /// Maps a playback volume (0...1) to an approximate phon level for the contour.
    public static func phonLevel(forVolume volume: Double, referencePhon: Double = 84) -> Double {
        let clamped = min(max(volume, 0.0001), 1)
        return max(20, referencePhon + 20 * log10(clamped))
    }
}
