import Foundation
import AEFoundation
import CAEDSP

// MARK: - Configuration

/// Stereo-to-immersive decomposition settings.
public struct AEStereoUpmixConfiguration: Codable, Sendable, Hashable {
    /// STFT size (1024 or 2048), power of two.
    public var fftSize: Int
    /// Analysis/synthesis overlap. 4 = 75 % overlap (COLA with a periodic Hann window).
    public var overlap: Int
    public var spatialIntensity: Double
    public var heightIntensity: Double
    public var bassAnchor: Double
    /// Below this frequency the signal stays strictly coherent and centred.
    public var bassCrossoverHz: Double
    /// Largest allowed coherent-centre gain reduction (0…1).
    public var maximumAmbientGain: Double

    public init(
        fftSize: Int = 2_048,
        overlap: Int = 4,
        spatialIntensity: Double = 0.7,
        heightIntensity: Double = 0.5,
        bassAnchor: Double = 0.7,
        bassCrossoverHz: Double = 120,
        maximumAmbientGain: Double = 0.8
    ) {
        self.fftSize = [1_024, 2_048].contains(fftSize) ? fftSize : 2_048
        self.overlap = max(2, min(8, overlap))
        self.spatialIntensity = min(max(spatialIntensity, 0), 1)
        self.heightIntensity = min(max(heightIntensity, 0), 1)
        self.bassAnchor = min(max(bassAnchor, 0), 1)
        self.bassCrossoverHz = bassCrossoverHz
        self.maximumAmbientGain = min(max(maximumAmbientGain, 0), 1)
    }
}

// MARK: - Result

/// The decomposed soundfield and the measurements that justify the claims made about it.
public struct AEStereoUpmixResult: Sendable {
    public var soundfield: AEFloatPCM
    public var provenance: AEImmersiveProvenance
    /// Correlation between the original mid signal and the decoded omni channel.
    public var monoCorrelation: Double
    /// Largest 1/3-octave energy difference between mid and omni, in dB.
    public var spectralDeviationDB: Double
    /// Mean coherence below the bass crossover.
    public var bassCoherence: Double
    /// Per-ERB-band inter-channel level difference in dB (positive = left louder).
    public var interChannelLevelDB: [Double]
    /// Per-ERB-band inter-channel phase difference in radians.
    public var interChannelPhaseRadians: [Double]
    /// Fraction of analysis frames that were bypassed as transients.
    public var transientBypassFraction: Double
    public var isMeasured: Bool
}

// MARK: - Up-mixer

/// Direct / ambient stereo decomposition into a first-to-third order HOA soundfield.
///
/// Analysis is a COLA STFT with a periodic Hann window. Per band it estimates inter-channel
/// coherence and level difference; coherent centre content is anchored forward, lateral content is
/// placed at ±60°, and the decorrelated remainder is spread over the field with a deterministic
/// all-pass phase diffuser. Sub-bass stays coherent, and fast broadband transients bypass the
/// spread so kick and snare attacks never smear.
public struct AEStereoUpmixer: Sendable {
    public var configuration: AEStereoUpmixConfiguration

    public init(configuration: AEStereoUpmixConfiguration = AEStereoUpmixConfiguration()) {
        self.configuration = configuration
    }

    public func render(left: [Float], right: [Float], sampleRate: Double, order: Int = 2) throws(AEError) -> AEStereoUpmixResult {
        guard order >= 1, order <= 3 else {
            throw AEError(code: .invalidArgument, message: "Stereo immersive rendering supports HOA orders 1…3.")
        }
        guard left.count == right.count, !left.isEmpty else {
            throw AEError(code: .invalidArgument, message: "Stereo channels must be equal, non-empty length.")
        }
        guard sampleRate >= 8_000, sampleRate <= 192_000 else {
            throw AEError(code: .invalidArgument, message: "Unsupported sample rate for immersive rendering.")
        }

        let fftSize = configuration.fftSize
        let hop = fftSize / configuration.overlap
        let channels = (order + 1) * (order + 1)
        let fft = try AEComplexFFT(size: fftSize)
        let window = AEWindow.periodicHann(fftSize)
        let frames = max(1, (left.count + hop - 1) / hop)

        // ── Pass 1: spectra and per-band statistics ─────────────────────────────
        let bandCount = ERBBands.count
        var crossReal = [Double](repeating: 0, count: bandCount)
        var crossImaginary = [Double](repeating: 0, count: bandCount)
        var autoLeft = [Double](repeating: 0, count: bandCount)
        var autoRight = [Double](repeating: 0, count: bandCount)
        var bandEnergy = [Double](repeating: 0, count: bandCount)
        var spectralFlux: [Double] = []
        spectralFlux.reserveCapacity(frames)
        var previousMagnitudes = [Double](repeating: 0, count: fftSize / 2 + 1)

        var frameSpectra: [(leftReal: [Double], leftImaginary: [Double], rightReal: [Double], rightImaginary: [Double])] = []
        frameSpectra.reserveCapacity(frames)

        for frame in 0..<frames {
            let start = frame * hop
            var lr = [Double](repeating: 0, count: fftSize)
            var li = [Double](repeating: 0, count: fftSize)
            var rr = [Double](repeating: 0, count: fftSize)
            var ri = [Double](repeating: 0, count: fftSize)
            for index in 0..<fftSize {
                let position = start + index
                if position < left.count {
                    lr[index] = Double(left[position]) * window[index]
                    rr[index] = Double(right[position]) * window[index]
                }
            }
            fft.transform(real: &lr, imaginary: &li)
            fft.transform(real: &rr, imaginary: &ri)
            frameSpectra.append((lr, li, rr, ri))

            var magnitudes = [Double](repeating: 0, count: fftSize / 2 + 1)
            var flux = 0.0
            for bin in 0...(fftSize / 2) {
                let magnitudeL = (lr[bin] * lr[bin] + li[bin] * li[bin]).squareRoot()
                let magnitudeR = (rr[bin] * rr[bin] + ri[bin] * ri[bin]).squareRoot()
                magnitudes[bin] = magnitudeL + magnitudeR
                let delta = magnitudes[bin] - previousMagnitudes[bin]
                if delta > 0 { flux += delta }
                if let band = ERBBands.band(forFrequency: Double(bin) * sampleRate / Double(fftSize)) {
                    // L·conj(R)
                    let re = lr[bin] * rr[bin] + li[bin] * ri[bin]
                    let im = li[bin] * rr[bin] - lr[bin] * ri[bin]
                    crossReal[band] += re
                    crossImaginary[band] += im
                    autoLeft[band] += magnitudeL * magnitudeL
                    autoRight[band] += magnitudeR * magnitudeR
                    bandEnergy[band] += magnitudeL * magnitudeL + magnitudeR * magnitudeR
                }
            }
            previousMagnitudes = magnitudes
            spectralFlux.append(flux)
        }

        let fluxMedian = Self.median(spectralFlux)
        let fluxThreshold = max(fluxMedian * 1.8, 1e-9)

        var coherence = [Double](repeating: 0, count: bandCount)
        for band in 0..<bandCount {
            let denominator = autoLeft[band] + autoRight[band]
            coherence[band] = denominator > 1e-15
                ? min(1, 2 * (crossReal[band] * crossReal[band] + crossImaginary[band] * crossImaginary[band]).squareRoot() / denominator)
                : 0
        }

        // ── Pass 2: decomposition and HOA synthesis ─────────────────────────────
        var channelReal = [[Double]](repeating: [Double](repeating: 0, count: fftSize), count: channels)
        var channelImaginary = [[Double]](repeating: [Double](repeating: 0, count: fftSize), count: channels)
        var output = [[Double]](repeating: [Double](repeating: 0, count: frames * hop + fftSize), count: channels)
        var windowPower = [Double](repeating: 0, count: frames * hop + fftSize)

        var shFront = [Double](repeating: 0, count: channels)
        var shLeft = [Double](repeating: 0, count: channels)
        var shRight = [Double](repeating: 0, count: channels)
        var shDiffuse = [Double](repeating: 0, count: channels)
        var shHeight = [Double](repeating: 0, count: channels)
        ae_hoa_encode(Int32(order), 0, 0, 0, &shFront)
        ae_hoa_encode(Int32(order), -60, 0, 20, &shLeft)
        ae_hoa_encode(Int32(order), 60, 0, 20, &shRight)
        ae_hoa_encode(Int32(order), 0, 0, 360, &shDiffuse)
        ae_hoa_encode(Int32(order), 0, 35, 90, &shHeight)

        var bypassedFrames = 0
        for frame in 0..<frames {
            let spectrum = frameSpectra[frame]
            let isTransient = spectralFlux[frame] > fluxThreshold
            if isTransient { bypassedFrames += 1 }

            for channel in 0..<channels {
                for bin in 0..<fftSize {
                    channelReal[channel][bin] = 0
                    channelImaginary[channel][bin] = 0
                }
            }

            for bin in 0...(fftSize / 2) {
                let frequency = Double(bin) * sampleRate / Double(fftSize)
                let band = ERBBands.band(forFrequency: frequency) ?? 0
                var bandCoherence = coherence[band]
                if frequency < configuration.bassCrossoverHz {
                    bandCoherence = 1
                }
                if isTransient {
                    bandCoherence = max(bandCoherence, 0.92)
                }
                let spatial = configuration.spatialIntensity
                let centerGain = 0.5 + 0.5 * bandCoherence
                let lateralGain = (1 - bandCoherence) * (0.5 + 0.5 * spatial)
                let ambientGain = min(configuration.maximumAmbientGain, (1 - bandCoherence) * 0.6)
                let heightGain = configuration.heightIntensity * (1 - bandCoherence) * 0.35

                let lr = spectrum.leftReal[bin], li = spectrum.leftImaginary[bin]
                let rr = spectrum.rightReal[bin], ri = spectrum.rightImaginary[bin]
                let midRe = (lr + rr) * 0.5
                let midIm = (li + ri) * 0.5
                let sideRe = (lr - rr) * 0.5
                let sideIm = (li - ri) * 0.5

                // Deterministic all-pass diffusion for the ambient component.
                let phase = Double(band) * 0.7 + Double(bin) * 0.13
                let cosPhase = cos(phase)
                let sinPhase = sin(phase)
                let ambientRe = (midRe * cosPhase - midIm * sinPhase) * ambientGain
                let ambientIm = (midRe * sinPhase + midIm * cosPhase) * ambientGain

                for channel in 0..<channels {
                    let re = midRe * centerGain * shFront[channel]
                        + sideRe * lateralGain * shRight[channel]
                        - sideRe * lateralGain * shLeft[channel]
                        + ambientRe * shDiffuse[channel]
                        + ambientRe * heightGain * shHeight[channel]
                    let im = midIm * centerGain * shFront[channel]
                        + sideIm * lateralGain * shRight[channel]
                        - sideIm * lateralGain * shLeft[channel]
                        + ambientIm * shDiffuse[channel]
                        + ambientIm * heightGain * shHeight[channel]
                    channelReal[channel][bin] += re
                    channelImaginary[channel][bin] += im
                    if bin > 0, bin < fftSize / 2 {
                        channelReal[channel][fftSize - bin] += re
                        channelImaginary[channel][fftSize - bin] -= im
                    }
                }
            }

            for channel in 0..<channels {
                fft.transform(real: &channelReal[channel], imaginary: &channelImaginary[channel], inverse: true)
                let start = frame * hop
                for index in 0..<fftSize {
                    output[channel][start + index] += channelReal[channel][index] * window[index]
                }
            }
            let start = frame * hop
            for index in 0..<fftSize {
                windowPower[start + index] += window[index] * window[index]
            }
        }

        // Normalize the overlap-add and produce planar float channels.
        for channel in 0..<channels {
            for index in 0..<output[channel].count {
                let power = windowPower[index]
                if power > 1e-9 { output[channel][index] /= power }
            }
        }

        let format = AEAudioFormat(
            sampleRate: sampleRate,
            sampleFormat: .float32,
            channelLayout: .ambisonic(order: order),
            codec: "LPCM"
        )
        let planar = output.map { $0.prefix(left.count).map(Float.init) }
        let soundfield = AEFloatPCM(format: format, channels: planar)

        // ── Measurements ───────────────────────────────────────────────────────
        let mid = (0..<left.count).map { (Double(left[$0]) + Double(right[$0])) * 0.5 }
        let omni = output.first ?? []
        let correlation = Self.correlation(mid, omni, count: left.count)
        let deviation = Self.thirdOctaveDeviation(mid, omni, sampleRate: sampleRate, count: left.count)
        let bassBand = ERBBands.band(forFrequency: 60) ?? 0
        var bassSum = 0.0
        var bassWeight = 0.0
        for band in 0...max(0, bassBand) {
            bassSum += coherence[band] * max(bandEnergy[band], 1e-12)
            bassWeight += max(bandEnergy[band], 1e-12)
        }
        let bassCoherence = bassWeight > 0 ? bassSum / bassWeight : 1

        return AEStereoUpmixResult(
            soundfield: soundfield,
            provenance: .immersiveStereo,
            monoCorrelation: correlation,
            spectralDeviationDB: deviation,
            bassCoherence: bassCoherence,
            interChannelLevelDB: (0..<bandCount).map { band in
                let left = max(autoLeft[band], 1e-20)
                let right = max(autoRight[band], 1e-20)
                return 10 * log10(left / right)
            },
            interChannelPhaseRadians: (0..<bandCount).map { band in
                atan2(crossImaginary[band], crossReal[band])
            },
            transientBypassFraction: frames > 0 ? Double(bypassedFrames) / Double(frames) : 0,
            isMeasured: true
        )
    }

    // MARK: Measurement helpers

    private static func correlation(_ a: [Double], _ b: [Double], count: Int) -> Double {
        let n = min(count, min(a.count, b.count))
        guard n > 0 else { return 0 }
        var sumA = 0.0, sumB = 0.0, sumAB = 0.0, sumAA = 0.0, sumBB = 0.0
        for index in 0..<n {
            sumA += a[index]; sumB += b[index]
            sumAB += a[index] * b[index]
            sumAA += a[index] * a[index]
            sumBB += b[index] * b[index]
        }
        let covariance = sumAB - sumA * sumB / Double(n)
        let varianceA = sumAA - sumA * sumA / Double(n)
        let varianceB = sumBB - sumB * sumB / Double(n)
        guard varianceA > 1e-18, varianceB > 1e-18 else { return 1 }
        return covariance / (varianceA * varianceB).squareRoot()
    }

    private static func thirdOctaveDeviation(_ a: [Double], _ b: [Double], sampleRate: Double, count: Int) -> Double {
        let bands: [Double] = [63, 125, 250, 500, 1_000, 2_000, 4_000, 8_000, 16_000]
        let energies: [(a: Double, b: Double)] = bands.map { center in
            let low = center / 1.26
            let high = center * 1.26
            return (
                bandEnergy(a, low: low, high: high, sampleRate: sampleRate, count: count),
                bandEnergy(b, low: low, high: high, sampleRate: sampleRate, count: count)
            )
        }
        // Only bands carrying meaningful program energy are compared; a −80 dB band is dominated
        // by window leakage and would report a meaningless ratio.
        let reference = energies.map { max($0.a, $0.b) }.max() ?? 0
        guard reference > 1e-18 else { return 0 }
        var maximum = 0.0
        for pair in energies {
            guard pair.a > reference * 1e-4, pair.b > reference * 1e-4 else { continue }
            maximum = max(maximum, abs(10 * log10(pair.b / pair.a)))
        }
        return maximum
    }

    private static func bandEnergy(_ signal: [Double], low: Double, high: Double, sampleRate: Double, count: Int) -> Double {
        // Goertzel-style single-bin energy sums over a coarse grid in the band.
        let n = min(count, signal.count)
        guard n > 0 else { return 0 }
        var total = 0.0
        var frequency = low
        let step = max(1, (high - low) / 8)
        while frequency <= high {
            let omega = 2 * Double.pi * frequency / sampleRate
            var real = 0.0, imaginary = 0.0
            for index in 0..<n {
                real += signal[index] * cos(omega * Double(index))
                imaginary += signal[index] * sin(omega * Double(index))
            }
            total += real * real + imaginary * imaginary
            frequency += step
        }
        return total
    }

    private static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        return sorted[sorted.count / 2]
    }
}

// MARK: - ERB bands

enum ERBBands {
    /// Fixed ERB-scale band edges in Hz.
    static let edges: [Double] = [
        20, 100, 200, 300, 400, 510, 630, 770, 920, 1_080, 1_270, 1_480, 1_720, 2_000,
        2_320, 2_700, 3_150, 3_700, 4_400, 5_300, 6_400, 7_700, 9_500, 12_000, 15_500, 20_000,
    ]

    static var count: Int { edges.count - 1 }

    static func band(forFrequency frequency: Double) -> Int? {
        guard frequency >= edges[0], frequency <= edges[edges.count - 1] else {
            return frequency < edges[0] ? 0 : count - 1
        }
        var low = 0
        var high = edges.count - 1
        while high - low > 1 {
            let middle = (low + high) / 2
            if edges[middle] <= frequency { low = middle } else { high = middle }
        }
        return min(max(low, 0), count - 1)
    }
}
