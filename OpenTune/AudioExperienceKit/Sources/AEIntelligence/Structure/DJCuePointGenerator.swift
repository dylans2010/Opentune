import Foundation

/// Derives mix-in/mix-out, vocal and phrase cues from measured beats, bars and sections.
public struct DJCuePointGenerator: Sendable {
    public init() {}

    public func cuePoints(
        beats: [Double],
        downbeats: [Double],
        sections: [AESection],
        vocalActivity: AEVocalActivityMap?,
        duration: Double,
        confidence: Double
    ) -> [AEDJCuePoint] {
        guard duration > 0 else { return [] }
        var cues: [AEDJCuePoint] = []

        func nearestDownbeat(to time: Double) -> Double? {
            guard !downbeats.isEmpty else { return nil }
            return downbeats.min { abs($0 - time) < abs($1 - time) }
        }
        func barNumber(for time: Double) -> Int? {
            guard !downbeats.isEmpty, let first = downbeats.first else { return nil }
            let index = downbeats.lastIndex(where: { $0 <= time + 0.001 })
            guard let index else { return nil }
            return Int(((downbeats[index] - first) / max(0.001, estimatedBarSeconds())).rounded()) + 1
        }
        func estimatedBarSeconds() -> Double {
            guard downbeats.count >= 2 else { return 2 }
            return (downbeats[downbeats.count - 1] - downbeats[0]) / Double(downbeats.count - 1)
        }
        func playbackConfidence(_ base: Double) -> Double {
            min(1, max(0, base * 0.6 + confidence * 0.4))
        }

        // Mix-in: first bar after the intro, or the first downbeat after 10 % of the track.
        if sections.count >= 2, let mixIn = nearestDownbeat(to: sections[1].startSeconds) {
            cues.append(AEDJCuePoint(kind: .mixIn, timeSeconds: mixIn, bar: barNumber(for: mixIn), confidence: playbackConfidence(sections[1].confidence)))
        } else if let first = downbeats.first(where: { $0 > duration * 0.1 }) {
            cues.append(AEDJCuePoint(kind: .mixIn, timeSeconds: first, bar: barNumber(for: first), confidence: playbackConfidence(0.3)))
        }

        // Mix-out: last structural boundary.
        if sections.count >= 2, let mixOut = nearestDownbeat(to: sections[sections.count - 1].startSeconds) {
            cues.append(AEDJCuePoint(kind: .mixOut, timeSeconds: mixOut, bar: barNumber(for: mixOut), confidence: playbackConfidence(sections[sections.count - 1].confidence)))
        }

        if let vocalActivity, !vocalActivity.mask.isEmpty {
            if let firstIndex = vocalActivity.mask.firstIndex(of: true) {
                let time = Double(firstIndex) / vocalActivity.frameRate
                cues.append(AEDJCuePoint(kind: .vocalEnter, timeSeconds: time, bar: barNumber(for: time), confidence: playbackConfidence(vocalActivity.confidence)))
            }
            if let lastIndex = vocalActivity.mask.lastIndex(of: true) {
                let time = Double(lastIndex) / vocalActivity.frameRate
                cues.append(AEDJCuePoint(kind: .vocalExit, timeSeconds: time, bar: barNumber(for: time), confidence: playbackConfidence(vocalActivity.confidence)))
            }
        }

        // Peak drop: start of the highest-energy section (only when the difference is meaningful).
        if sections.count >= 2, let loudest = sections.max(by: { $0.energy < $1.energy }) {
            let sortedEnergy = sections.map(\.energy).sorted()
            let median = sortedEnergy[sortedEnergy.count / 2]
            let contrast = median > 0 ? (loudest.energy - median) / median : 0
            if contrast > 0.15, let drop = nearestDownbeat(to: loudest.startSeconds) {
                cues.append(AEDJCuePoint(kind: .peakDrop, timeSeconds: drop, bar: barNumber(for: drop), confidence: playbackConfidence(loudest.confidence)))
            }
        }

        // Loopable phrases inside sections that are long enough for 8 or 16 bars.
        let bar = estimatedBarSeconds()
        guard bar > 0.2 else { return cues.sorted { $0.timeSeconds < $1.timeSeconds } }
        for section in sections {
            let bars = Int((section.durationSeconds / bar).rounded(.down))
            for loopBars in [16, 8] where bars >= loopBars {
                if let start = nearestDownbeat(to: section.startSeconds), start >= section.startSeconds - 0.05 {
                    cues.append(
                        AEDJCuePoint(
                            kind: .loopPhrase,
                            timeSeconds: start,
                            bar: barNumber(for: start),
                            loopBars: loopBars,
                            confidence: playbackConfidence(section.confidence)
                        )
                    )
                    break
                }
            }
        }

        // Deduplicate identical (kind, time) pairs and keep chronological order.
        var seen = Set<String>()
        return cues
            .sorted { $0.timeSeconds < $1.timeSeconds }
            .filter { cue in
                let key = "\(cue.kind.rawValue)-\(Int(cue.timeSeconds * 10))"
                return seen.insert(key).inserted
            }
    }
}
