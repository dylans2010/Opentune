import Foundation

/// Builds multi-resolution, three-band waveform peak pyramids for scrubbing and Now Playing.
///
/// Each level stores the true sample minimum/maximum and the low/mid/high band RMS per bin. Bands
/// are separated by cascaded one-pole low-passes at 200 Hz and 2 kHz, which is sufficient for a
/// display orientation signal and cheap enough to run over long files.
public struct MipmappedRGBWaveformBuilder: Sendable {
    public static let defaultLevels = [64, 256, 1_024, 4_096]

    public init() {}

    public func build(
        channels: [[Float]],
        sampleRate: Double,
        levels: [Int] = MipmappedRGBWaveformBuilder.defaultLevels
    ) -> AEWaveformPyramid {
        let frameCount = channels.first?.count ?? 0
        guard frameCount > 0, sampleRate > 0 else {
            return AEWaveformPyramid(levels: [], sampleRate: sampleRate, frameCount: frameCount)
        }

        // Mono fold-down for min/max and band orientation.
        var mono = [Float](repeating: 0, count: frameCount)
        let gain = 1 / Float(max(1, channels.count))
        for channel in channels {
            let count = min(frameCount, channel.count)
            for index in 0..<count { mono[index] += channel[index] * gain }
        }

        let lowCoefficient = Float(1 - exp(-2 * Double.pi * 200 / sampleRate))
        let midCoefficient = Float(1 - exp(-2 * Double.pi * 2_000 / sampleRate))
        var lowState: Float = 0
        var midState: Float = 0

        var sortedLevels = Array(Set(levels.filter { $0 >= 8 })).sorted()
        if sortedLevels.isEmpty { sortedLevels = [256] }

        let bins = sortedLevels.map { ceilDiv(frameCount, $0) }
        var minimums = sortedLevels.map { _ in [Float]() }
        var maximums = sortedLevels.map { _ in [Float]() }
        var lowEnergy = sortedLevels.map { _ in [Float]() }
        var midEnergy = sortedLevels.map { _ in [Float]() }
        var highEnergy = sortedLevels.map { _ in [Float]() }

        for level in sortedLevels.indices {
            let count = bins[level]
            minimums[level] = [Float](repeating: .greatestFiniteMagnitude, count: count)
            maximums[level] = [Float](repeating: -.greatestFiniteMagnitude, count: count)
            lowEnergy[level] = [Float](repeating: 0, count: count)
            midEnergy[level] = [Float](repeating: 0, count: count)
            highEnergy[level] = [Float](repeating: 0, count: count)
        }

        for index in 0..<frameCount {
            let sample = mono[index]
            lowState += lowCoefficient * (sample - lowState)
            midState += midCoefficient * (sample - midState)
            let low = lowState
            let mid = midState - lowState
            let high = sample - midState

            for level in sortedLevels.indices {
                let samplesPerBin = sortedLevels[level]
                let bin = index / samplesPerBin
                guard bin < bins[level] else { continue }
                minimums[level][bin] = min(minimums[level][bin], sample)
                maximums[level][bin] = max(maximums[level][bin], sample)
                lowEnergy[level][bin] += low * low
                midEnergy[level][bin] += mid * mid
                highEnergy[level][bin] += high * high
            }
        }

        var resultLevels: [AEWaveformLevel] = []
        for level in sortedLevels.indices {
            let samplesPerBin = sortedLevels[level]
            var bands: [AEWaveformBand] = []
            bands.reserveCapacity(bins[level])
            for bin in 0..<bins[level] {
                let count = Float(min(samplesPerBin, frameCount - bin * samplesPerBin))
                let divisor = max(1, count)
                func rms(_ energy: Float) -> Float { min(1, (energy / divisor).squareRoot()) }
                bands.append(
                    AEWaveformBand(
                        minimum: minimums[level][bin].isFinite ? minimums[level][bin] : 0,
                        maximum: maximums[level][bin].isFinite ? maximums[level][bin] : 0,
                        lowEnergy: rms(lowEnergy[level][bin]),
                        midEnergy: rms(midEnergy[level][bin]),
                        highEnergy: rms(highEnergy[level][bin])
                    )
                )
            }
            resultLevels.append(AEWaveformLevel(samplesPerBin: samplesPerBin, bins: bands))
        }
        return AEWaveformPyramid(levels: resultLevels, sampleRate: sampleRate, frameCount: frameCount)
    }

    private func ceilDiv(_ numerator: Int, _ denominator: Int) -> Int {
        guard denominator > 0 else { return 0 }
        return (numerator + denominator - 1) / denominator
    }
}
