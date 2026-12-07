import Foundation

/// Pitch-class naming and Camelot/Open Key helpers shared across the MIR engine.
public enum AEMusicTheory {
    public static let pitchClassNames = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
    public static let asciiPitchClassNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

    /// Camelot wheel number for a major key, indexed from C.
    private static let majorCamelot = [8, 3, 10, 5, 12, 7, 2, 9, 4, 11, 6, 1]
    private static let minorCamelot = [5, 12, 7, 2, 9, 4, 11, 6, 1, 8, 3, 10]

    public static func name(for pitchClass: Int, preferASCII: Bool = false) -> String {
        let index = ((pitchClass % 12) + 12) % 12
        return preferASCII ? asciiPitchClassNames[index] : pitchClassNames[index]
    }

    public static func camelot(pitchClass: Int, mode: AEKeyEstimate.Mode) -> String {
        let index = ((pitchClass % 12) + 12) % 12
        switch mode {
        case .major: return "\(majorCamelot[index])B"
        case .minor: return "\(minorCamelot[index])A"
        }
    }

    /// Open Key notation: 1d = C major, 1m = A minor, increasing by fifths.
    public static func openKey(pitchClass: Int, mode: AEKeyEstimate.Mode) -> String {
        let index = ((pitchClass % 12) + 12) % 12
        // Position on the circle of fifths relative to C (major) / A (minor).
        let majorPosition = (index * 7) % 12
        let minorPosition = ((index - 9 + 12) % 12 * 7) % 12
        switch mode {
        case .major: return "\(majorPosition + 1)d"
        case .minor: return "\(minorPosition + 1)m"
        }
    }

    /// Krumhansl–Kessler key profiles.
    public static let majorProfile: [Double] = [
        6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88,
    ]
    public static let minorProfile: [Double] = [
        6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17,
    ]

    public static func correlation(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        let meanA = a.reduce(0, +) / Double(a.count)
        let meanB = b.reduce(0, +) / Double(b.count)
        var numerator = 0.0
        var denomA = 0.0
        var denomB = 0.0
        for index in 0..<a.count {
            let da = a[index] - meanA
            let db = b[index] - meanB
            numerator += da * db
            denomA += da * da
            denomB += db * db
        }
        guard denomA > 0, denomB > 0 else { return 0 }
        return numerator / (denomA.squareRoot() * denomB.squareRoot())
    }

    /// Chord templates as pitch-class sets with weights.
    public static func chordTemplate(root: Int, quality: AEChordEstimate.Quality) -> [Double] {
        var weights = [Double](repeating: 0, count: 12)
        func add(_ interval: Int, _ weight: Double) {
            weights[((root + interval) % 12 + 12) % 12] += weight
        }
        switch quality {
        case .major:
            add(0, 1.0); add(4, 0.9); add(7, 0.8)
        case .minor:
            add(0, 1.0); add(3, 0.9); add(7, 0.8)
        case .dominant7:
            add(0, 1.0); add(4, 0.85); add(7, 0.75); add(10, 0.7)
        case .minor7:
            add(0, 1.0); add(3, 0.85); add(7, 0.75); add(10, 0.7)
        case .major7:
            add(0, 1.0); add(4, 0.85); add(7, 0.75); add(11, 0.7)
        case .diminished:
            add(0, 1.0); add(3, 0.85); add(6, 0.85)
        case .suspended2:
            add(0, 1.0); add(2, 0.9); add(7, 0.8)
        case .suspended4:
            add(0, 1.0); add(5, 0.9); add(7, 0.8)
        }
        return weights
    }

    public static func midiNote(forFrequency frequency: Double, reference: Double = 440) -> Double {
        guard frequency > 0 else { return 0 }
        return 69 + 12 * log2(frequency / reference)
    }

    public static func frequency(forMIDINote note: Double) -> Double {
        440 * pow(2, (note - 69) / 12)
    }
}
