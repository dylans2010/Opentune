import Foundation

/// Structural segmentation from a self-similarity matrix and checkerboard novelty kernel.
///
/// Labels are structural identities (A, B, C …), not semantic guesses. When a boundary's novelty
/// does not clear the confidence gate the section is labelled `Segment N` instead of inventing a
/// musical role.
public struct AESSegmenter: Sendable {
    public var minimumSectionSeconds: Double
    public var checkerboardRadius: Int
    public var peakThresholdStdDev: Double

    public init(minimumSectionSeconds: Double = 3, checkerboardRadius: Int = 8, peakThresholdStdDev: Double = 0.35) {
        self.minimumSectionSeconds = minimumSectionSeconds
        self.checkerboardRadius = max(2, checkerboardRadius)
        self.peakThresholdStdDev = max(0.1, peakThresholdStdDev)
    }

    public func segment(
        features: [[Double]],
        frameRate: Double,
        energy: [Double],
        duration: Double
    ) -> [AESection] {
        guard frameRate > 0, features.count > 8, duration > 0 else {
            return [AESection(index: 0, startSeconds: 0, endSeconds: duration, label: "Segment 1", confidence: 0, energy: energy.max() ?? 0)]
        }

        // Light temporal smoothing reduces single-frame descriptor noise without blurring a
        // section boundary by more than one analysis window.
        let smoothed: [[Double]] = features.indices.map { index in
            guard index > 0, index + 1 < features.count else { return features[index] }
            let previous = features[index - 1]
            let next = features[index + 1]
            let width = min(previous.count, min(features[index].count, next.count))
            return (0..<width).map { (previous[$0] + 2 * features[index][$0] + next[$0]) / 4 }
        }
        let normalized = smoothed.map { vector -> [Double] in
            let norm = vector.reduce(0) { $0 + $1 * $1 }.squareRoot()
            guard norm > 1e-9 else { return vector }
            return vector.map { $0 / norm }
        }

        // Self-similarity matrix (cosine), bounded for large tracks.
        let count = normalized.count
        var similarity = [[Double]](repeating: [Double](repeating: 0, count: count), count: count)
        for row in 0..<count {
            for column in row..<count {
                var sum = 0.0
                let a = normalized[row]
                let b = normalized[column]
                for index in 0..<min(a.count, b.count) { sum += a[index] * b[index] }
                similarity[row][column] = sum
                similarity[column][row] = sum
            }
        }

        // Checkerboard novelty.
        let radius = min(checkerboardRadius, count / 4)
        guard radius >= 2 else { return fallback(duration: duration, energy: energy) }
        var novelty = [Double](repeating: 0, count: count)
        for center in radius..<(count - radius) {
            var sum = 0.0
            for rowOffset in -radius..<radius {
                for columnOffset in -radius..<radius {
                    let row = center + rowOffset
                    let column = center + columnOffset
                    let sign = (rowOffset < 0) == (columnOffset < 0) ? -1.0 : 1.0
                    let gaussian = exp(-0.5 * (pow(Double(rowOffset) / Double(radius), 2) + pow(Double(columnOffset) / Double(radius), 2)))
                    sum += sign * similarity[row][column] * gaussian
                }
            }
            novelty[center] = sum / Double(radius * radius)
        }

        // Boundary contrast: cosine distance between the mean feature vector of the preceding
        // window and the following window. Where the checkerboard kernel is broad, this term is
        // sharp and localizes a change exactly. The two are combined after normalization.
        var contrast = [Double](repeating: 0, count: count)
        if count > radius * 2 {
            let dimension = normalized[0].count
            for center in radius..<(count - radius) {
                var dot = 0.0
                var leftSquare = 0.0
                var rightSquare = 0.0
                for offset in 0..<radius {
                    let left = normalized[center - radius + offset]
                    let right = normalized[center + offset]
                    for bin in 0..<min(dimension, min(left.count, right.count)) {
                        dot += left[bin] * right[bin]
                        leftSquare += left[bin] * left[bin]
                        rightSquare += right[bin] * right[bin]
                    }
                }
                let denominator = max(1e-12, (leftSquare * rightSquare).squareRoot())
                contrast[center] = max(0, 1 - dot / denominator)
            }
        }

        func normalizedToUnit(_ values: [Double]) -> [Double] {
            let maximum = values.max() ?? 0
            guard maximum > 1e-12 else { return values }
            return values.map { $0 / maximum }
        }
        let noveltyUnit = normalizedToUnit(novelty)
        let contrastUnit = normalizedToUnit(contrast)
        var combined = [Double](repeating: 0, count: count)
        for frame in 0..<count {
            combined[frame] = 0.4 * noveltyUnit[frame] + 0.6 * contrastUnit[frame]
        }

        // Robust peak picking. The standard deviation is replaced by a MAD-based estimate so a
        // single very strong boundary does not raise the threshold above every real one.
        let mean = combined.reduce(0, +) / Double(combined.count)
        let deviations = combined.map { abs($0 - mean) }.sorted()
        let medianDeviation = deviations.isEmpty ? 0 : deviations[deviations.count / 2]
        let robustSigma = max(medianDeviation * 1.4826, 1e-9)
        let threshold = mean + peakThresholdStdDev * robustSigma
        var candidates: [(frame: Int, value: Double)] = []
        guard count > 2 else { return fallback(duration: duration, energy: energy) }
        for frame in 1..<(count - 1) where combined[frame] > threshold
            && combined[frame] >= combined[frame - 1]
            && combined[frame] >= combined[frame + 1] {
            candidates.append((frame, combined[frame]))
        }

        // Accept boundaries strongest-first so a weak early peak cannot block a real boundary.
        let minimumGap = max(2, Int(minimumSectionSeconds * frameRate))
        var accepted: [Int] = []
        for candidate in candidates.sorted(by: { $0.value > $1.value }) {
            guard candidate.frame >= minimumGap, count - candidate.frame >= minimumGap else { continue }
            if accepted.allSatisfy({ abs($0 - candidate.frame) >= minimumGap }) {
                accepted.append(candidate.frame)
            }
            if accepted.count >= 64 { break }
        }

        var boundaries = [0] + accepted.sorted()
        if boundaries.last != count { boundaries.append(count) }
        // Drop degenerate sections that survived the edge filter.
        boundaries = boundaries.enumerated().filter { index, value in
            index == 0 || index == boundaries.count - 1 || value - boundaries[index - 1] >= 1
        }.map(\.element)
        guard boundaries.count >= 2 else { return fallback(duration: duration, energy: energy) }

        // Build raw sections and their average chroma for repetition labelling.
        var raw: [(start: Int, end: Int, chroma: [Double], energy: Double, novelty: Double)] = []
        for index in 0..<(boundaries.count - 1) {
            let start = boundaries[index]
            let end = min(count, boundaries[index + 1])
            guard end > start else { continue }
            // Repetition identity is harmonic: use the chroma bins only, not MFCC/energy.
            let chromaCount = min(12, normalized[start].count)
            var chroma = [Double](repeating: 0, count: chromaCount)
            var energySum = 0.0
            for frame in start..<end {
                for bin in 0..<chromaCount { chroma[bin] += normalized[frame][bin] }
                if !energy.isEmpty { energySum += energy[min(frame, energy.count - 1)] }
            }
            let length = Double(end - start)
            chroma = chroma.map { $0 / length }
            let noveltyValue = candidates.first { $0.frame == start }?.value ?? 0
            raw.append((start, end, chroma, energySum / length, noveltyValue))
        }

        // Repetition labelling by chroma correlation.
        var labels: [Int] = []
        var clusterRepresentatives: [[Double]] = []
        for section in raw {
            if let index = clusterRepresentatives.firstIndex(where: { AEMusicTheory.correlation($0, section.chroma) > 0.9 }) {
                labels.append(index)
            } else {
                clusterRepresentatives.append(section.chroma)
                labels.append(clusterRepresentatives.count - 1)
            }
        }
        let clusterSizes = Dictionary(grouping: labels, by: { $0 }).mapValues(\.count)
        let letters = ["A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "K", "L"]

        var sections: [AESection] = []
        for (index, section) in raw.enumerated() {
            let cluster = labels[index]
            let peakValue = section.novelty
            let confidence = peakValue > threshold * 1.3 ? min(0.95, 0.5 + (peakValue - threshold) / max(1e-9, threshold)) : 0.25
            let repeated = (clusterSizes[cluster] ?? 0) > 1
            let label: String
            if repeated, cluster < letters.count {
                label = letters[cluster]
            } else if confidence >= 0.5 {
                label = "Section \(index + 1)"
            } else {
                label = "Segment \(index + 1)"
            }
            sections.append(
                AESection(
                    index: index,
                    startSeconds: Double(section.start) / frameRate,
                    endSeconds: min(duration, Double(section.end) / frameRate),
                    label: label,
                    confidence: confidence,
                    energy: section.energy
                )
            )
        }
        return sections
    }

    private func fallback(duration: Double, energy: [Double]) -> [AESection] {
        [AESection(index: 0, startSeconds: 0, endSeconds: duration, label: "Segment 1", confidence: 0, energy: energy.max() ?? 0)]
    }
}
