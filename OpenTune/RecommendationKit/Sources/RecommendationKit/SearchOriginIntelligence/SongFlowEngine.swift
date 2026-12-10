import Foundation

public struct SongFlowAssessment: Hashable, Sendable {
    public var score: Double
    public var evidenceCount: Int
    public var isAbrupt: Bool

    public init(score: Double, evidenceCount: Int, isAbrupt: Bool) {
        self.score = score.isFinite ? AffinityMath.clamp(score, 0, 1) : 0
        self.evidenceCount = max(0, evidenceCount)
        self.isAbrupt = isAbrupt
    }
}

public enum SongFlowEngine {
    public static let abruptThreshold = 0.22
    public static let strongCompatibilityThreshold = 0.35

    public static func assess(signals: AnchorRelevanceSignals) -> SongFlowAssessment {
        let rawEntries: [(value: Double?, weight: Double)] = [
            (signals.musicalFlow, 0.35),
            (signals.moodEnergyCompatibility, 0.25),
            (signals.tempoRhythmCompatibility, 0.20),
            (signals.transitionCompatibility, 0.20),
        ]
        let entries: [(value: Double, weight: Double)] = rawEntries.compactMap { entry in
            guard let value = entry.value else { return nil }
            return (value, entry.weight)
        }
        guard !entries.isEmpty else {
            return SongFlowAssessment(score: 0, evidenceCount: 0, isAbrupt: false)
        }
        let totalWeight = entries.reduce(0) { $0 + $1.weight }
        let score = entries.reduce(0) { $0 + $1.value * $1.weight } / totalWeight
        let strongest = entries.map(\.value).max() ?? 0
        let isAbrupt = entries.count >= 2 && score < abruptThreshold && strongest < strongCompatibilityThreshold
        return SongFlowAssessment(score: score, evidenceCount: entries.count, isAbrupt: isAbrupt)
    }
}
