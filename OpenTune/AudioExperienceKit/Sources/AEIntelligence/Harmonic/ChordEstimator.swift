import Foundation

/// Template-based chord estimation over per-frame chroma.
public struct ChordEstimator: Sendable {
    public var minimumConfidence: Double
    public var minimumDurationSeconds: Double

    public init(minimumConfidence: Double = 0.35, minimumDurationSeconds: Double = 0.35) {
        self.minimumConfidence = minimumConfidence
        self.minimumDurationSeconds = minimumDurationSeconds
    }

    public func estimate(chroma: [[Double]], frameRate: Double, tuningCents: Double = 0) -> [AEChordEstimate] {
        guard frameRate > 0, !chroma.isEmpty else { return [] }
        let templateCount = 12 * AEChordEstimate.Quality.allCases.count
        var templates: [(root: Int, quality: AEChordEstimate.Quality, weights: [Double])] = []
        templates.reserveCapacity(templateCount)
        for root in 0..<12 {
            for quality in AEChordEstimate.Quality.allCases {
                templates.append((root, quality, AEMusicTheory.chordTemplate(root: root, quality: quality)))
            }
        }

        var labels: [(best: Int, confidence: Double)] = []
        labels.reserveCapacity(chroma.count)
        for frame in chroma {
            var bestIndex = 0
            var bestScore = -Double.infinity
            var secondScore = -Double.infinity
            for (index, template) in templates.enumerated() {
                let score = AEMusicTheory.correlation(frame, template.weights)
                if score > bestScore {
                    secondScore = bestScore
                    bestScore = score
                    bestIndex = index
                } else if score > secondScore {
                    secondScore = score
                }
            }
            let margin = bestScore - secondScore
            let confidence = min(1, max(0, 0.5 * bestScore + 2 * margin))
            labels.append((bestIndex, confidence))
        }

        // Merge consecutive identical labels into segments.
        var segments: [(start: Int, end: Int, confidence: Double)] = []
        var current = 0
        for index in 1...labels.count {
            if index == labels.count || labels[index].best != labels[current].best {
                let averageConfidence = (current..<index).reduce(0.0) { $0 + labels[$1].confidence } / Double(index - current)
                segments.append((current, index, averageConfidence))
                current = index
            }
        }

        var result: [AEChordEstimate] = []
        for segment in segments {
            let duration = Double(segment.end - segment.start) / frameRate
            guard duration >= minimumDurationSeconds, segment.confidence >= minimumConfidence else { continue }
            let template = templates[labels[segment.start].best]
            result.append(
                AEChordEstimate(
                    startSeconds: Double(segment.start) / frameRate,
                    durationSeconds: duration,
                    rootPitchClass: template.root,
                    rootName: AEMusicTheory.name(for: template.root),
                    quality: template.quality,
                    confidence: segment.confidence
                )
            )
        }
        return result
    }
}
