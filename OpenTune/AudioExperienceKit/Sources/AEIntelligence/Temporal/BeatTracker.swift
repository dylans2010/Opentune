import Foundation
import AEFoundation

public struct AEBeatTrackingResult: Sendable {
    public var bpm: Double
    public var confidence: Double
    public var beats: [Double]
    public var downbeats: [Double]
    public var timeSignature: AETimeSignature?
    public var tempoMap: [AETempoSample]
    public var swingRatio: Double
    public var rhythmicDensity: Double
}

/// Tempo estimation by autocorrelation followed by dynamic-programming (Viterbi) beat tracking.
///
/// The classical failure mode of autocorrelation tempo estimation is the octave error: a click
/// track at 120 BPM has strong autocorrelation at both 0.5 s and 1.0 s. This tracker resolves the
/// ambiguity with a *grid coverage* term: a tempo hypothesis is only as good as the share of onset
/// energy that falls on its grid. A 60 BPM grid explains every other click of a 120 BPM track
/// (coverage ≈ 0.5), while the 120 BPM grid explains all of them (coverage ≈ 1.0). A 60 BPM click
/// track shows the opposite pattern, so its true tempo still wins. No fixed half/double preference
/// is imposed.
public struct BeatTracker: Sendable {
    public var minimumBPM: Double
    public var maximumBPM: Double
    public var tightness: Double
    /// Length in seconds of the sliding windows used for the tempo map.
    public var tempoWindowSeconds: Double
    public var tempoHopSeconds: Double

    public init(
        minimumBPM: Double = 60,
        maximumBPM: Double = 200,
        tightness: Double = 60,
        tempoWindowSeconds: Double = 4,
        tempoHopSeconds: Double = 2
    ) {
        self.minimumBPM = minimumBPM
        self.maximumBPM = maximumBPM
        self.tightness = tightness
        self.tempoWindowSeconds = tempoWindowSeconds
        self.tempoHopSeconds = tempoHopSeconds
    }

    public func track(envelope: AEOnsetEnvelope) -> AEBeatTrackingResult? {
        let onset = envelope.values
        let frameRate = envelope.frameRate
        guard onset.count > 32, frameRate > 0 else { return nil }

        let totalOnsetEnergy = onset.reduce(0, +)
        guard totalOnsetEnergy > 1e-9 else { return nil }

        let minimumLag = max(2, Int((60 / maximumBPM * frameRate).rounded()))
        let maximumLag = max(minimumLag + 1, Int((60 / minimumBPM * frameRate).rounded()))
        guard maximumLag < onset.count / 2 else { return nil }

        let localTempi = tempoMapValues(
            onset: onset,
            frameRate: frameRate,
            minimumLag: minimumLag,
            maximumLag: maximumLag
        )
        let localMedian = median(localTempi.map(\.bpm))

        // First pass: coverage-aware lag search over the whole range (or restricted around the
        // dominant local tempo when a tempo map exists, which keeps a ramping track coherent).
        var searchLower = minimumLag
        var searchUpper = maximumLag
        if let localMedian, !localTempi.isEmpty {
            let tolerance = 0.08
            searchLower = max(minimumLag, Int((60 / (localMedian * (1 + tolerance)) * frameRate).rounded()))
            searchUpper = min(maximumLag, Int((60 / (localMedian * (1 - tolerance)) * frameRate).rounded()))
            if searchUpper <= searchLower {
                searchLower = minimumLag
                searchUpper = maximumLag
            }
        }

        let correlations = autocorrelation(onset: onset, minimumLag: minimumLag, limit: min(maximumLag * 4, onset.count / 2))
        guard let hypothesis = bestTempo(
            onset: onset,
            frameRate: frameRate,
            minimumLag: searchLower,
            maximumLag: searchUpper,
            correlations: correlations,
            totalEnergy: totalOnsetEnergy
        ) else { return nil }

        let period = hypothesis.period
        let bpm = hypothesis.bpm

        // Re-lock the phase with the refined fractional period.
        let phase = bestPhase(onset: onset, period: period, totalEnergy: totalOnsetEnergy).phase
        var gridBeats: [Double] = []
        var position = Double(phase)
        if position > 0 { position -= period } // include a beat at or before zero when phase is late
        if position < 0 { position += period }
        while position < Double(onset.count) {
            if position >= 0 { gridBeats.append(position / frameRate) }
            position += period
        }
        guard gridBeats.count >= 4 else { return nil }

        // Phase-locked grid coverage is also an honest confidence value.
        let coverage = bestPhase(onset: onset, period: period, totalEnergy: totalOnsetEnergy).coverage
        let confidence = min(1, max(0.05, coverage))

        // Meter is estimated against the raw analysis frames, then every wall-clock time is
        // corrected for the STFT window's lead so beats line up with the audible transients.
        let (signature, rawDownbeats) = meterAndDownbeats(
            accent: envelope.lowBand,
            beats: gridBeats,
            frameRate: frameRate
        )
        let offset = envelope.timeOffsetSeconds
        let correctedBeats = gridBeats.map { $0 + offset }
        let correctedDownbeats = rawDownbeats.map { $0 + offset }

        // Viterbi beat sequence: used for swing, density and articulation, not for the grid.
        let snapped = viterbiBeats(
            onset: onset,
            period: period,
            tightness: tightness,
            frameRate: frameRate
        )

        var intervals: [Double] = []
        for index in 1..<snapped.count {
            let interval = snapped[index] - snapped[index - 1]
            if interval > 0.15, interval < 2.5 { intervals.append(interval) }
        }

        var swingRatios: [Double] = []
        if intervals.count >= 4 {
            for index in stride(from: 0, to: intervals.count - 1, by: 2) {
                let first = intervals[index]
                let second = intervals[index + 1]
                let shorter = min(first, second)
                let longer = max(first, second)
                if shorter > 1e-6 { swingRatios.append(longer / shorter) }
            }
        }
        let swingRatio = swingRatios.isEmpty ? 1.0 : swingRatios.sorted()[swingRatios.count / 2]

        var peakCount = 0
        if onset.count > 2 {
            for index in 1..<(onset.count - 1)
            where onset[index] > 0.35 && onset[index] >= onset[index - 1] && onset[index] > onset[index + 1] {
                peakCount += 1
            }
        }
        let duration = Double(onset.count) / frameRate
        let rhythmicDensity = duration > 0 ? Double(peakCount) / duration : 0

        let tempoMap = localTempi.map {
            AETempoSample(timeSeconds: $0.timeSeconds, bpm: $0.bpm, confidence: $0.confidence)
        }
        let resolvedMap: [AETempoSample]
        if tempoMap.isEmpty {
            resolvedMap = [AETempoSample(timeSeconds: duration / 2, bpm: bpm, confidence: confidence)]
        } else {
            resolvedMap = tempoMap
        }

        return AEBeatTrackingResult(
            bpm: bpm,
            confidence: confidence,
            beats: correctedBeats,
            downbeats: correctedDownbeats,
            timeSignature: signature,
            tempoMap: resolvedMap,
            swingRatio: swingRatio,
            rhythmicDensity: rhythmicDensity
        )
    }

    // MARK: - Tempo hypotheses

    private struct TempoHypothesis {
        var lag: Int
        var period: Double
        var phase: Int
        var bpm: Double
        var coverage: Double
        var score: Double
    }

    private struct LocalTempo {
        var timeSeconds: Double
        var bpm: Double
        var confidence: Double
    }

    private func bestTempo(
        onset: [Double],
        frameRate: Double,
        minimumLag: Int,
        maximumLag: Int,
        correlations: [Double],
        totalEnergy: Double
    ) -> TempoHypothesis? {
        guard maximumLag > minimumLag else { return nil }
        var best: TempoHypothesis?
        let limit = correlations.count - 1

        for lag in minimumLag...maximumLag {
            guard lag >= 1, lag <= limit else { continue }
            let rawBPM = 60 * frameRate / Double(lag)
            guard rawBPM >= minimumBPM * 0.95, rawBPM <= maximumBPM * 1.05 else { continue }

            // Comb score over multiples: a true tempo also correlates at 2×, 3×, 4×.
            var comb = correlations[lag]
            var weight = 0.55
            var multiple = 2
            while multiple <= 4, lag * multiple <= limit {
                comb += correlations[lag * multiple] * weight
                weight *= 0.55
                multiple += 1
            }
            guard comb > 0 else { continue }

            let prior = exp(-0.5 * pow(log2(rawBPM / 120) / 1.1, 2))
            let grid = bestPhase(onset: onset, period: Double(lag), totalEnergy: totalEnergy)
            // Coverage is squared: explaining half of the musical events is a much weaker claim
            // than explaining all of them. This is what removes octave errors in both directions.
            let coverageFactor = max(0.02, grid.coverage * grid.coverage)
            let score = comb * prior * coverageFactor
            let candidate = TempoHypothesis(
                lag: lag,
                period: Double(lag),
                phase: grid.phase,
                bpm: rawBPM,
                coverage: grid.coverage,
                score: score
            )
            if best == nil || score > best!.score {
                best = candidate
            }
        }
        guard var result = best else { return nil }

        // Parabolic refinement around the winning lag.
        if result.lag > 1, result.lag + 1 < correlations.count {
            let left = correlations[result.lag - 1]
            let center = correlations[result.lag]
            let right = correlations[result.lag + 1]
            let denominator = left - 2 * center + right
            if abs(denominator) > 1e-12 {
                let offset = 0.5 * (left - right) / denominator
                let refined = Double(result.lag) + min(0.45, max(-0.45, offset))
                if refined > 1 {
                    result.period = refined
                    result.bpm = 60 * frameRate / refined
                    result.phase = bestPhase(onset: onset, period: refined, totalEnergy: totalEnergy).phase
                }
            }
        }
        return result
    }

    /// Best phase for an isochronous grid and the share of onset energy it explains.
    private func bestPhase(onset: [Double], period: Double, totalEnergy: Double) -> (phase: Int, coverage: Double) {
        guard period >= 2, !onset.isEmpty, totalEnergy > 0 else { return (0, 0) }
        let steps = max(1, Int(period.rounded(.down)))
        var bestPhase = 0
        var bestEnergy = -Double.infinity
        for step in 0..<steps {
            var energy = 0.0
            var position = Double(step)
            var hits = 0
            while position < Double(onset.count) {
                let index = Int(position.rounded())
                if index >= 0, index < onset.count {
                    var localMaximum = 0.0
                    let lower = max(0, index - 1)
                    let upper = min(onset.count - 1, index + 1)
                    if upper >= lower {
                        for candidate in lower...upper { localMaximum = max(localMaximum, onset[candidate]) }
                    }
                    energy += localMaximum
                    hits += 1
                }
                position += period
            }
            guard hits >= 3 else { continue }
            let mean = energy / Double(hits)
            if mean > bestEnergy {
                bestEnergy = mean
                bestPhase = step
            }
        }

        var energy = 0.0
        var position = Double(bestPhase)
        while position < Double(onset.count) {
            let index = Int(position.rounded())
            if index >= 0, index < onset.count {
                var localMaximum = 0.0
                let lower = max(0, index - 1)
                let upper = min(onset.count - 1, index + 1)
                if upper >= lower {
                    for candidate in lower...upper { localMaximum = max(localMaximum, onset[candidate]) }
                }
                energy += localMaximum
            }
            position += period
        }
        return (bestPhase, min(1, energy / totalEnergy))
    }

    private func autocorrelation(onset: [Double], minimumLag: Int, limit: Int) -> [Double] {
        var correlations = [Double](repeating: 0, count: limit + 2)
        guard limit > minimumLag else { return correlations }
        for lag in minimumLag...limit {
            var sum = 0.0
            let count = onset.count - lag
            guard count > 0 else { break }
            for index in 0..<count { sum += onset[index] * onset[index + lag] }
            correlations[lag] = sum / Double(count)
        }
        // Extend by one so a parabolic refinement at the top of the range is safe.
        if limit + 1 < correlations.count { correlations[limit + 1] = correlations[limit] }
        return correlations
    }

    private func tempoMapValues(
        onset: [Double],
        frameRate: Double,
        minimumLag: Int,
        maximumLag: Int
    ) -> [LocalTempo] {
        let windowFrames = max(32, Int(tempoWindowSeconds * frameRate))
        let hopFrames = max(2, Int(tempoHopSeconds * frameRate))
        guard onset.count >= windowFrames else {
            let totalEnergy = onset.reduce(0, +)
            guard totalEnergy > 0 else { return [] }
            let correlations = autocorrelation(onset: onset, minimumLag: minimumLag, limit: min(maximumLag * 4, onset.count / 2))
            guard let hypothesis = bestTempo(
                onset: onset,
                frameRate: frameRate,
                minimumLag: minimumLag,
                maximumLag: min(maximumLag, max(minimumLag + 1, onset.count / 2)),
                correlations: correlations,
                totalEnergy: totalEnergy
            ) else { return [] }
            return [LocalTempo(timeSeconds: Double(onset.count) / frameRate / 2, bpm: hypothesis.bpm, confidence: hypothesis.coverage)]
        }

        var output: [LocalTempo] = []
        var start = 0
        while start + windowFrames <= onset.count {
            let window = Array(onset[start..<(start + windowFrames)])
            let totalEnergy = window.reduce(0, +)
            if totalEnergy > 1e-9 {
                let correlations = autocorrelation(
                    onset: window,
                    minimumLag: minimumLag,
                    limit: min(maximumLag * 4, window.count / 2)
                )
                if let hypothesis = bestTempo(
                    onset: window,
                    frameRate: frameRate,
                    minimumLag: minimumLag,
                    maximumLag: min(maximumLag, max(minimumLag + 1, window.count / 2)),
                    correlations: correlations,
                    totalEnergy: totalEnergy
                ) {
                    output.append(
                        LocalTempo(
                            timeSeconds: Double(start + windowFrames / 2) / frameRate,
                            bpm: hypothesis.bpm,
                            confidence: min(1, hypothesis.coverage)
                        )
                    )
                }
            }
            start += hopFrames
        }
        return output
    }

    private func median(_ values: [Double]) -> Double? {
        let sorted = values.filter { $0.isFinite && $0 > 0 }.sorted()
        guard !sorted.isEmpty else { return nil }
        let middle = sorted.count / 2
        if sorted.count % 2 == 0 { return (sorted[middle - 1] + sorted[middle]) / 2 }
        return sorted[middle]
    }

    // MARK: - Viterbi path

    private func viterbiBeats(onset: [Double], period: Double, tightness: Double, frameRate: Double) -> [Double] {
        let count = onset.count
        guard count > 2, period >= 2 else { return [] }
        var score = onset
        var backlink = [Int](repeating: -1, count: count)
        let minimumGap = max(1, Int(period * 0.5))
        let maximumGap = max(minimumGap + 1, Int(period * 2.0))

        for frame in 0..<count {
            let low = max(0, frame - maximumGap)
            let high = frame - minimumGap
            guard high >= low else { continue }
            var bestPrevious = -1
            var bestValue = -Double.infinity
            for previous in low...high {
                let ratio = Double(frame - previous) / period
                let penalty = tightness * pow(log(ratio), 2)
                let candidate = score[previous] - penalty
                if candidate > bestValue {
                    bestValue = candidate
                    bestPrevious = previous
                }
            }
            if bestPrevious >= 0, bestValue > -Double.infinity {
                score[frame] = onset[frame] + bestValue
                backlink[frame] = bestPrevious
            }
        }

        let endLowerBound = max(0, count - maximumGap)
        var endFrame = endLowerBound
        var endScore = -Double.infinity
        if endLowerBound < count {
            for frame in endLowerBound..<count where score[frame] > endScore {
                endScore = score[frame]
                endFrame = frame
            }
        }

        var beatFrames: [Int] = []
        var cursor = endFrame
        var guardCounter = 0
        while cursor >= 0 && guardCounter < count {
            beatFrames.append(cursor)
            cursor = backlink[cursor]
            guardCounter += 1
        }
        beatFrames.reverse()

        let snapRadius = max(1, Int(period * 0.25))
        var snapped: [Int] = []
        for frame in beatFrames {
            var best = frame
            var bestValue = onset[frame]
            let lower = max(0, frame - snapRadius)
            let upper = min(count - 1, frame + snapRadius)
            if upper >= lower {
                for candidate in lower...upper where onset[candidate] > bestValue {
                    bestValue = onset[candidate]
                    best = candidate
                }
            }
            snapped.append(best)
        }
        return snapped.map { Double($0) / frameRate }
    }

    // MARK: - Meter

    /// Estimates the bar length by scoring bass/kick accents at each possible bar phase.
    public func meterAndDownbeats(accent: [Double], beats: [Double], frameRate: Double) -> (AETimeSignature?, [Double]) {
        guard beats.count >= 8, !accent.isEmpty else { return (nil, []) }
        var accentAtBeat: [Double] = []
        for beat in beats {
            let frame = Int(beat * frameRate)
            let lower = max(0, frame - 2)
            let upper = min(accent.count - 1, frame + 2)
            var value = 0.0
            if upper >= lower { for index in lower...upper { value = max(value, accent[index]) } }
            accentAtBeat.append(value)
        }
        let meanAccent = accentAtBeat.reduce(0, +) / Double(accentAtBeat.count)
        guard meanAccent > 1e-9 else { return (nil, []) }

        var best: (bar: Int, phase: Int, score: Double) = (4, 0, 0)
        var secondScore = 0.0
        for bar in [4, 3, 2, 5, 6, 7] {
            for phase in 0..<bar {
                var sum = 0.0
                var count = 0
                var index = phase
                while index < accentAtBeat.count {
                    sum += accentAtBeat[index]
                    count += 1
                    index += bar
                }
                guard count >= 2 else { continue }
                let prior = bar == 4 ? 1.05 : (bar == 3 ? 1.0 : 0.97)
                let score = (sum / Double(count)) / meanAccent * prior
                if score > best.score {
                    secondScore = best.score
                    best = (bar, phase, score)
                } else if score > secondScore {
                    secondScore = score
                }
            }
        }
        let margin = max(0, best.score - secondScore)
        let confidence = min(1, max(0, margin * 1.5))
        let signature = AETimeSignature(beatsPerBar: best.bar, beatUnit: 4, confidence: confidence)
        let downbeats = stride(from: best.phase, to: beats.count, by: best.bar).map { beats[$0] }
        return (signature, downbeats)
    }
}
