import Foundation

/// Krumhansl–Schmuckler key estimation over a folded chroma profile.
public struct KeyEstimator: Sendable {
    public init() {}

    public func estimate(chroma: [Double]) -> AEKeyEstimate? {
        guard chroma.count == 12 else { return nil }
        let total = chroma.reduce(0, +)
        guard total > 1e-9 else { return nil }
        let normalized = chroma.map { $0 / total }

        var scored: [(pitchClass: Int, mode: AEKeyEstimate.Mode, score: Double)] = []
        for pitchClass in 0..<12 {
            for mode in [AEKeyEstimate.Mode.major, .minor] {
                let profile = mode == .major ? AEMusicTheory.majorProfile : AEMusicTheory.minorProfile
                let rotated = (0..<12).map { profile[((($0 - pitchClass) % 12) + 12) % 12] }
                let profileScore = AEMusicTheory.correlation(normalized, rotated)
                // Combine the broad key profile with direct tonic-triad evidence. Without the
                // second term a bare C major triad correlates strongly with E minor's profile.
                let triad = AEMusicTheory.chordTemplate(root: pitchClass, quality: mode == .major ? .major : .minor)
                let triadScore = AEMusicTheory.correlation(normalized, triad)
                let score = profileScore * 0.7 + triadScore * 0.3
                scored.append((pitchClass, mode, score))
            }
        }
        scored.sort { $0.score > $1.score }
        guard let best = scored.first else { return nil }
        let second = scored.dropFirst().first?.score ?? 0
        let margin = best.score - second
        let confidence = min(1, max(0, 0.45 + margin * 3 + max(0, best.score) * 0.25))
        return AEKeyEstimate(
            tonic: AEMusicTheory.name(for: best.pitchClass),
            pitchClass: best.pitchClass,
            mode: best.mode,
            confidence: confidence,
            camelot: AEMusicTheory.camelot(pitchClass: best.pitchClass, mode: best.mode),
            openKey: AEMusicTheory.openKey(pitchClass: best.pitchClass, mode: best.mode)
        )
    }

    /// Harmonic compatibility used by DJ/shuffle planning: 1.0 for identical keys, 0.9 for
    /// neighbours on the Camelot wheel, 0.75 for the relative major/minor.
    public func harmonicCompatibility(_ a: AEKeyEstimate, _ b: AEKeyEstimate) -> Double {
        if a.pitchClass == b.pitchClass && a.mode == b.mode { return 1 }
        let numberA = Int(a.camelot.dropLast()) ?? 0
        let numberB = Int(b.camelot.dropLast()) ?? 0
        let letterA = a.camelot.last
        let letterB = b.camelot.last
        if letterA == letterB {
            let distance = min((numberA - numberB + 12) % 12, (numberB - numberA + 12) % 12)
            if distance == 0 { return 0.95 }
            if distance == 1 { return 0.9 }
            if distance == 7 { return 0.6 }
        }
        if letterA != letterB && a.pitchClass == b.pitchClass { return 0.8 }
        return 0.35
    }
}
