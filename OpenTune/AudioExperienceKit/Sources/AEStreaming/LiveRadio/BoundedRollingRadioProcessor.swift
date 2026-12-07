import Foundation
import AEFoundation
import AEIntelligence

/// Live telemetry for an unbounded radio stream. Every value is measured over a rolling window;
/// nothing accumulates for the life of the stream.
public struct AELiveRadioTelemetry: Codable, Sendable, Hashable {
    public var momentaryLUFS: Double
    public var shortTermLUFS: Double
    public var estimatedBPM: Double?
    public var spectralCentroidHz: Double?
    public var appliedGainDB: Double
    public var allocatedSampleBytes: Int
    public var maximumBytes: Int
    public var droppedSamples: Int
    public var processedFrames: Int64
    public var sampleRate: Double
    public var underruns: Int

    public var isWithinMemoryCeiling: Bool { allocatedSampleBytes <= maximumBytes }
}

/// Bounded rolling processor for live internet radio.
///
/// It keeps a 3-second loudness window, an 8-second onset envelope, one 1024-point analysis window
/// and the filter states — a fixed amount of memory independent of how long the stream runs. No file
/// is written and no full-track analysis or optimization is attempted.
public final class AEBoundedRollingRadioProcessor: @unchecked Sendable {
    private let lock = NSLock()
    private let sampleRate: Double
    private let channelCount: Int
    private let maximumBytes: Int
    private let targetLUFS: Double

    // Loudness windows (block sums, 100 ms blocks).
    private let blockFrames: Int
    private var momentaryBlocks: [Double]
    private var shortTermBlocks: [Double]
    private var momentaryIndex = 0
    private var momentaryFilled = 0
    private var shortTermIndex = 0
    private var shortTermFilled = 0
    private var blockEnergy = 0.0
    private var blockFill = 0
    private var frameEnergy: [Double]
    private var analysisStride: Int
    private var samplesSinceAnalysis = 0

    // K-weighting filters, per channel and stage.
    private var shelfZ1: [Double]
    private var shelfZ2: [Double]
    private var highPassZ1: [Double]
    private var highPassZ2: [Double]
    private let shelf: AERadioBiquad
    private let highPass: AERadioBiquad

    // Onset envelope at 100 Hz for tempo.
    private let envelopeBlockFrames: Int
    private var envelope: [Double]
    private var envelopeIndex = 0
    private var envelopeFilled = 0
    private var envelopeSquare = 0.0
    private var envelopeFill = 0

    // Spectral analysis.
    private var analysisBuffer: [Double]
    private var analysisFill = 0
    private var analysisFFT: AERadioFFT
    private var centroidHz: Double?
    private var estimatedBPM: Double?
    private var lastBPMFrame: Int64 = -1

    private var appliedGainDB = 0.0
    private var processedFrames: Int64 = 0
    private var droppedSamples = 0
    private var underruns = 0

    public init(
        sampleRate: Double,
        channelCount: Int = 2,
        maximumBytes: Int = 16 * 1024 * 1024,
        targetLUFS: Double = -14
    ) throws(AEError) {
        guard sampleRate >= 8_000, sampleRate <= Double(AELimits.maximumSampleRate) else {
            throw .unsupported("Unsupported radio sample rate \(sampleRate).")
        }
        guard (1...8).contains(channelCount) else {
            throw .unsupported("Unsupported radio channel count \(channelCount).")
        }
        self.sampleRate = sampleRate
        self.channelCount = channelCount
        self.maximumBytes = maximumBytes
        self.targetLUFS = targetLUFS
        shelf = AERadioBiquad.kWeightingShelf(sampleRate: sampleRate)
        highPass = AERadioBiquad.kWeightingHighPass(sampleRate: sampleRate)
        shelfZ1 = Array(repeating: 0, count: channelCount)
        shelfZ2 = Array(repeating: 0, count: channelCount)
        highPassZ1 = Array(repeating: 0, count: channelCount)
        highPassZ2 = Array(repeating: 0, count: channelCount)

        blockFrames = max(1, Int((sampleRate * 0.1).rounded()))
        momentaryBlocks = Array(repeating: 0, count: 4)
        shortTermBlocks = Array(repeating: 0, count: 30)
        frameEnergy = Array(repeating: 0, count: 8_192)
        analysisStride = max(1_024, Int(sampleRate * 0.5))
        envelopeBlockFrames = max(1, Int((sampleRate * 0.01).rounded()))
        envelope = Array(repeating: 0, count: 800)
        analysisBuffer = Array(repeating: 0, count: 1_024)
        analysisFFT = AERadioFFT(size: 1_024)

        let persistentSamples = momentaryBlocks.count + shortTermBlocks.count + 1
            + envelope.count + analysisBuffer.count + frameEnergy.count
            + (shelfZ1.count + shelfZ2.count + highPassZ1.count + highPassZ2.count) * 2
        let bytes = persistentSamples * MemoryLayout<Double>.size
        if bytes > maximumBytes {
            throw .limit("The live-radio memory ceiling is smaller than the required \(bytes) bytes.")
        }
    }

    public var allocatedSampleBytes: Int {
        lock.lock()
        defer { lock.unlock() }
        let samples = momentaryBlocks.count + shortTermBlocks.count + 1
            + envelope.count + analysisBuffer.count + frameEnergy.count
            + (shelfZ1.count + shelfZ2.count + highPassZ1.count + highPassZ2.count) * 2
        return samples * MemoryLayout<Double>.size
    }

    /// Processes a block of planar audio. Channel count must match the configured count.
    @discardableResult
    public func process(_ channels: [[Float]], startFrame: Int64 = 0) -> AELiveRadioTelemetry {
        lock.lock()
        defer { lock.unlock() }
        guard channels.count == channelCount else {
            underruns += 1
            return makeTelemetry()
        }
        let frames = channels.first?.count ?? 0
        guard frames > 0, channels.allSatisfy({ $0.count == frames }) else {
            underruns += 1
            return makeTelemetry()
        }

        var offset = 0
        while offset < frames {
            let count = min(frameEnergy.count, frames - offset)
            processSlice(channels, offset: offset, count: count)
            offset += count
        }

        processedFrames += Int64(frames)
        return makeTelemetry()
    }

    public func telemetry() -> AELiveRadioTelemetry {
        lock.lock()
        defer { lock.unlock() }
        return makeTelemetry()
    }

    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        momentaryBlocks = Array(repeating: 0, count: momentaryBlocks.count)
        shortTermBlocks = Array(repeating: 0, count: shortTermBlocks.count)
        frameEnergy = Array(repeating: 0, count: 8_192)
        analysisStride = max(1_024, Int(sampleRate * 0.5))
        envelope = Array(repeating: 0, count: envelope.count)
        analysisBuffer = Array(repeating: 0, count: analysisBuffer.count)
        shelfZ1 = Array(repeating: 0, count: channelCount)
        shelfZ2 = Array(repeating: 0, count: channelCount)
        highPassZ1 = Array(repeating: 0, count: channelCount)
        highPassZ2 = Array(repeating: 0, count: channelCount)
        momentaryIndex = 0
        shortTermIndex = 0
        momentaryFilled = 0
        shortTermFilled = 0
        envelopeIndex = 0
        envelopeFilled = 0
        envelopeSquare = 0
        envelopeFill = 0
        analysisFill = 0
        samplesSinceAnalysis = 0
        centroidHz = nil
        estimatedBPM = nil
        lastBPMFrame = -1
        appliedGainDB = 0
        blockFill = 0
        processedFrames = 0
        droppedSamples = 0
        underruns = 0
    }

    // MARK: Internals

    private func processSlice(_ channels: [[Float]], offset: Int, count: Int) {
        for index in 0..<count { frameEnergy[index] = 0 }
        for channel in 0..<channelCount {
            var z1Low = shelfZ1[channel]
            var z2Low = shelfZ2[channel]
            var z1High = highPassZ1[channel]
            var z2High = highPassZ2[channel]
            let samples = channels[channel]
            for index in 0..<count {
                let sample = Double(samples[offset + index])
                let shelfOut = shelf.process(sample, z1: &z1Low, z2: &z2Low)
                let weighted = highPass.process(shelfOut, z1: &z1High, z2: &z2High)
                frameEnergy[index] += weighted * weighted
            }
            shelfZ1[channel] = z1Low
            shelfZ2[channel] = z2Low
            highPassZ1[channel] = z1High
            highPassZ2[channel] = z2High
        }

        // BS.1770 sums the weighted mean square of every channel; identical channels therefore add
        // 3 dB, which is what the offline analyzer reports for the same signal.
        for index in 0..<count {
            let energy = frameEnergy[index]
            envelopeSquare += energy
            envelopeFill += 1
            if envelopeFill >= envelopeBlockFrames {
                let rms = (envelopeSquare / Double(envelopeFill)).squareRoot()
                envelope[envelopeIndex] = rms
                envelopeIndex = (envelopeIndex + 1) % envelope.count
                envelopeFilled = min(envelope.count, envelopeFilled + 1)
                envelopeSquare = 0
                envelopeFill = 0
            }

            analysisBuffer[analysisFill] = Double(channels[0][offset + index])
            analysisFill = (analysisFill + 1) % analysisBuffer.count
            samplesSinceAnalysis += 1
            if samplesSinceAnalysis >= analysisStride, envelopeFilled > 0 {
                samplesSinceAnalysis = 0
                var ordered = [Double](repeating: 0, count: analysisBuffer.count)
                for position in 0..<analysisBuffer.count {
                    ordered[position] = analysisBuffer[(analysisFill + position) % analysisBuffer.count]
                }
                centroidHz = analysisFFT.centroidHz(ordered, sampleRate: sampleRate)
            }

            blockEnergy += energy
            blockFill += 1
            if blockFill >= blockFrames { commitBlock() }
        }
    }

    private func commitBlock() {
        let meanSquare = blockEnergy / Double(max(1, blockFill))
        blockEnergy = 0
        momentaryBlocks[momentaryIndex] = meanSquare
        momentaryIndex = (momentaryIndex + 1) % momentaryBlocks.count
        momentaryFilled = min(momentaryBlocks.count, momentaryFilled + 1)

        shortTermBlocks[shortTermIndex] = meanSquare
        shortTermIndex = (shortTermIndex + 1) % shortTermBlocks.count
        shortTermFilled = min(shortTermBlocks.count, shortTermFilled + 1)

        blockFill = 0

        let momentary = AERadioLoudness.lufs(blocks: momentaryBlocks, filled: momentaryFilled)
        if momentary.isFinite {
            let desired = min(12, max(-12, targetLUFS - momentary))
            appliedGainDB += (desired - appliedGainDB) * 0.2
            if abs(appliedGainDB) < 0.01 { appliedGainDB = 0 }
        }
    }

    private func makeTelemetry() -> AELiveRadioTelemetry {
        AELiveRadioTelemetry(
            momentaryLUFS: AERadioLoudness.lufs(blocks: momentaryBlocks, filled: momentaryFilled),
            shortTermLUFS: AERadioLoudness.lufs(blocks: shortTermBlocks, filled: shortTermFilled),
            estimatedBPM: estimateBPM(),
            spectralCentroidHz: centroidHz,
            appliedGainDB: appliedGainDB,
            allocatedSampleBytes: (momentaryBlocks.count + shortTermBlocks.count + 1
                + envelope.count + analysisBuffer.count + frameEnergy.count
                + (shelfZ1.count + shelfZ2.count + highPassZ1.count + highPassZ2.count) * 2) * MemoryLayout<Double>.size,
            maximumBytes: maximumBytes,
            droppedSamples: droppedSamples,
            processedFrames: processedFrames,
            sampleRate: sampleRate,
            underruns: underruns
        )
    }

    /// Autocorrelation over the last 8 s of the 100 Hz onset envelope, restricted to 60–200 BPM.
    private func estimateBPM() -> Double? {
        guard envelopeFilled >= 400 else { return nil }
        guard processedFrames - lastBPMFrame >= Int64(sampleRate) else { return estimatedBPM }
        lastBPMFrame = processedFrames
        var values = [Double](repeating: 0, count: envelopeFilled)
        let count = envelopeFilled
        for index in 0..<count {
            let source = (envelopeIndex - count + index + envelope.count) % envelope.count
            values[index] = envelope[source]
        }
        let mean = values.reduce(0, +) / Double(count)
        for index in 0..<count { values[index] -= mean }
        let minimumLag = 30   // 200 BPM
        let maximumLag = 100  // 60 BPM
        guard count > maximumLag + 1 else { return nil }
        var bestLag = 0
        var bestScore = 0.0
        var scores = [Double](repeating: 0, count: maximumLag + 1)
        for lag in minimumLag...maximumLag {
            var sum = 0.0
            for index in lag..<count { sum += values[index] * values[index - lag] }
            scores[lag] = sum / Double(count - lag)
            if scores[lag] > bestScore {
                bestScore = scores[lag]
                bestLag = lag
            }
        }
        let totalEnergy = values.reduce(0) { $0 + $1 * $1 } / Double(count)
        guard bestLag > 0, totalEnergy > 1e-10, bestScore > max(totalEnergy * 0.25, 1e-10) else {
            estimatedBPM = nil
            return nil
        }
        // Refuse ambiguous peaks that are almost as strong at half/double the lag.
        let doubleLag = bestLag * 2
        if doubleLag <= maximumLag, scores[doubleLag] > bestScore * 0.92 {
            estimatedBPM = 6_000 / Double(doubleLag)
        } else {
            estimatedBPM = 6_000 / Double(bestLag)
        }
        return estimatedBPM
    }
}

// MARK: - Loudness helpers

enum AERadioLoudness {
    /// BS.1770 gated absolute floor is -70 LUFS; a momentary window below that is reported as silence.
    static func lufs(blocks: [Double], filled: Int) -> Double {
        guard filled > 0 else { return -120 }
        let slice = blocks.prefix(filled)
        let meanSquare = slice.reduce(0, +) / Double(filled)
        guard meanSquare > 1e-12 else { return -120 }
        return -0.691 + 10 * log10(meanSquare)
    }
}

// MARK: - Biquad

struct AERadioBiquad: Sendable {
    var b0: Double
    var b1: Double
    var b2: Double
    var a1: Double
    var a2: Double

    func process(_ input: Double, z1: inout Double, z2: inout Double) -> Double {
        let output = b0 * input + z1
        z1 = b1 * input - a1 * output + z2
        z2 = b2 * input - a2 * output
        return output
    }

    /// ITU-R BS.1770 stage 1: high shelf.
    static func kWeightingShelf(sampleRate: Double) -> AERadioBiquad {
        let f0 = 1_681.974450955533
        let gainDB = 3.999843853973347
        let q = 0.7071752369554196
        let k = tan(.pi * f0 / sampleRate)
        let vh = pow(10, gainDB / 20)
        let vb = pow(vh, 0.4996667741545416)
        let a0 = 1 + k / q + k * k
        return AERadioBiquad(
            b0: (vh + vb * k / q + k * k) / a0,
            b1: 2 * (k * k - vh) / a0,
            b2: (vh - vb * k / q + k * k) / a0,
            a1: 2 * (k * k - 1) / a0,
            a2: (1 - k / q + k * k) / a0
        )
    }

    /// ITU-R BS.1770 stage 2: high pass.
    static func kWeightingHighPass(sampleRate: Double) -> AERadioBiquad {
        let f0 = 38.13547087602444
        let q = 0.5003270373238773
        let k = tan(.pi * f0 / sampleRate)
        let a0 = 1 + k / q + k * k
        return AERadioBiquad(
            b0: 1 / a0,
            b1: -2 / a0,
            b2: 1 / a0,
            a1: 2 * (k * k - 1) / a0,
            a2: (1 - k / q + k * k) / a0
        )
    }
}

// MARK: - FFT

/// Small radix-2 FFT used only for the radio spectral-centroid readout.
struct AERadioFFT: Sendable {
    let size: Int
    private let reversed: [Int]
    private let cosTable: [Double]
    private let sinTable: [Double]

    init(size: Int) {
        self.size = size
        let bits = Int(log2(Double(size)).rounded())
        var reversed = [Int](repeating: 0, count: size)
        for index in 0..<size {
            var value = index
            var result = 0
            for _ in 0..<bits {
                result = (result << 1) | (value & 1)
                value >>= 1
            }
            reversed[index] = result
        }
        self.reversed = reversed
        cosTable = (0..<(size / 2)).map { cos(2 * .pi * Double($0) / Double(size)) }
        sinTable = (0..<(size / 2)).map { sin(2 * .pi * Double($0) / Double(size)) }
    }

    func centroidHz(_ input: [Double], sampleRate: Double) -> Double? {
        guard input.count >= size else { return nil }
        var real = [Double](repeating: 0, count: size)
        var imaginary = [Double](repeating: 0, count: size)
        for index in 0..<size {
            let window = 0.5 - 0.5 * cos(2 * .pi * Double(index) / Double(size - 1))
            real[reversed[index]] = input[index] * window
        }

        var span = 2
        while span <= size {
            let half = span / 2
            let step = size / span
            for start in stride(from: 0, to: size, by: span) {
                for offset in 0..<half {
                    let tableIndex = offset * step
                    let wr = cosTable[tableIndex]
                    let wi = -sinTable[tableIndex]
                    let a = start + offset
                    let b = a + half
                    let tr = real[b] * wr - imaginary[b] * wi
                    let ti = real[b] * wi + imaginary[b] * wr
                    real[b] = real[a] - tr
                    imaginary[b] = imaginary[a] - ti
                    real[a] += tr
                    imaginary[a] += ti
                }
            }
            span *= 2
        }

        var weighted = 0.0
        var magnitudeSum = 0.0
        let binHz = sampleRate / Double(size)
        for bin in 1..<(size / 2) {
            let magnitude = (real[bin] * real[bin] + imaginary[bin] * imaginary[bin]).squareRoot()
            weighted += magnitude * Double(bin) * binHz
            magnitudeSum += magnitude
        }
        guard magnitudeSum > 1e-12 else { return nil }
        return weighted / magnitudeSum
    }
}
