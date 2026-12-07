import Foundation

/// ITU-R BS.1770-5 loudness, LRA, sample/true peak and dynamics metrics.
///
/// K-weighting coefficients are designed from the standard analog prototypes for the actual sample
/// rate rather than reusing the 48 kHz table, so 44.1 kHz material is measured on its own terms.
public struct LoudnessAnalyzer: Sendable {
    public var absoluteGateLUFS: Double
    public var relativeGateLU: Double
    public var lraRelativeGateLU: Double

    public init(absoluteGateLUFS: Double = -70, relativeGateLU: Double = -10, lraRelativeGateLU: Double = -20) {
        self.absoluteGateLUFS = absoluteGateLUFS
        self.relativeGateLU = relativeGateLU
        self.lraRelativeGateLU = lraRelativeGateLU
    }

    // MARK: Biquad

    struct Biquad {
        var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
        var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0

        mutating func reset() { x1 = 0; x2 = 0; y1 = 0; y2 = 0 }

        mutating func process(_ input: Double) -> Double {
            let output = b0 * input + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
            x2 = x1; x1 = input
            y2 = y1; y1 = output
            return output
        }
    }

    /// BS.1770 K-weighting, designed from the standard analog prototypes at the actual rate.
    ///
    /// The shelf coefficients follow the published bilinear-transform derivation (the same one
    /// libebur128 and pyloudnorm use), not an RBJ cookbook shelf, so 997 Hz measures 0 dB.
    static func kWeighting(sampleRate: Double) -> (Biquad, Biquad) {
        // Stage 1: high shelf.
        let f0 = 1_681.974450955533
        let gain = 3.999843853973347
        let q = 0.7071752369554196
        let k = tan(Double.pi * f0 / sampleRate)
        let vh = pow(10, gain / 20)
        let vb = pow(vh, 0.4996667741545416)
        let a0 = 1 + k / q + k * k
        var shelf = Biquad()
        shelf.b0 = (vh + vb * k / q + k * k) / a0
        shelf.b1 = 2 * (k * k - vh) / a0
        shelf.b2 = (vh - vb * k / q + k * k) / a0
        shelf.a1 = 2 * (k * k - 1) / a0
        shelf.a2 = (1 - k / q + k * k) / a0

        // Stage 2: RLB high-pass.
        let f1 = 38.13547087602444
        let q1 = 0.5003270373238773
        let k1 = tan(Double.pi * f1 / sampleRate)
        let a1 = 1 + k1 / q1 + k1 * k1
        var highpass = Biquad()
        highpass.b0 = 1 / a1
        highpass.b1 = -2 / a1
        highpass.b2 = 1 / a1
        highpass.a1 = 2 * (k1 * k1 - 1) / a1
        highpass.a2 = (1 - k1 / q1 + k1 * k1) / a1
        return (shelf, highpass)
    }

    // MARK: Analysis

    public func analyze(channels: [[Float]], sampleRate: Double) -> AELoudnessMetrics? {
        guard sampleRate > 0, !channels.isEmpty, let first = channels.first, !first.isEmpty else { return nil }
        let frameCount = first.count
        guard channels.allSatisfy({ $0.count == frameCount }) else { return nil }

        var weighted: [[Double]] = []
        weighted.reserveCapacity(channels.count)
        var samplePeak: Float = 0
        for channel in channels {
            let (shelf, highpass) = Self.kWeighting(sampleRate: sampleRate)
            var shelfFilter = shelf
            var highpassFilter = highpass
            var output = [Double](repeating: 0, count: frameCount)
            for index in 0..<frameCount {
                let value = Double(channel[index])
                samplePeak = max(samplePeak, abs(channel[index]))
                output[index] = highpassFilter.process(shelfFilter.process(value))
            }
            weighted.append(output)
        }

        let blockSize = max(1, Int(0.4 * sampleRate))
        let hopSize = max(1, Int(0.1 * sampleRate))
        let blockCount = max(1, (frameCount - 1) / hopSize + 1)

        var blockPowers: [Double] = []
        blockPowers.reserveCapacity(blockCount)
        for block in 0..<blockCount {
            let start = block * hopSize
            let end = min(frameCount, start + blockSize)
            guard end > start else { break }
            var sum = 0.0
            for channel in weighted {
                var energy = 0.0
                for index in start..<end {
                    energy += channel[index] * channel[index]
                }
                sum += energy / Double(end - start)
            }
            blockPowers.append(sum)
        }
        guard !blockPowers.isEmpty else { return nil }

        func loudness(_ power: Double) -> Double {
            power > 0 ? -0.691 + 10 * log10(power) : -Double.infinity
        }

        // Integrated loudness with absolute and relative gating.
        let absoluteGated = blockPowers.filter { loudness($0) >= absoluteGateLUFS }
        var integrated = -Double.infinity
        if !absoluteGated.isEmpty {
            let meanPower = absoluteGated.reduce(0, +) / Double(absoluteGated.count)
            let relativeThreshold = loudness(meanPower) + relativeGateLU
            let relativeGated = blockPowers.filter { loudness($0) >= absoluteGateLUFS && loudness($0) >= relativeThreshold }
            let finalPower = relativeGated.isEmpty
                ? meanPower
                : relativeGated.reduce(0, +) / Double(relativeGated.count)
            integrated = loudness(finalPower)
        }

        // Short-term (3 s) and momentary (400 ms) envelopes.
        let shortTermWindow = max(1, Int(3.0 * sampleRate))
        let shortTermHop = max(1, Int(0.1 * sampleRate))
        var shortTerm: [Double] = []
        var momentary: [Double] = []
        var index = 0
        while index + shortTermWindow <= frameCount {
            var sum = 0.0
            for channel in weighted {
                var energy = 0.0
                for sample in index..<(index + shortTermWindow) {
                    energy += channel[sample] * channel[sample]
                }
                sum += energy / Double(shortTermWindow)
            }
            shortTerm.append(loudness(sum))
            index += shortTermHop
        }
        for block in 0..<blockPowers.count { momentary.append(loudness(blockPowers[block])) }

        var lra = 0.0
        if shortTerm.count >= 2 {
            let absolute = shortTerm.filter { $0 >= absoluteGateLUFS }
            if absolute.count >= 2 {
                let meanPower = absolute.reduce(0.0) { $0 + pow(10, ($1 + 0.691) / 10) } / Double(absolute.count)
                let relativeThreshold = loudness(meanPower) + lraRelativeGateLU
                let gated = shortTerm.filter { $0 >= absoluteGateLUFS && $0 >= relativeThreshold }.sorted()
                if gated.count >= 2 {
                    func percentile(_ fraction: Double) -> Double {
                        let position = fraction * Double(gated.count - 1)
                        let lower = Int(floor(position))
                        let upper = min(gated.count - 1, lower + 1)
                        let weight = position - Double(lower)
                        return gated[lower] * (1 - weight) + gated[upper] * weight
                    }
                    lra = max(0, percentile(0.95) - percentile(0.10))
                }
            }
        }

        var rmsEnergy = 0.0
        var samples = 0
        for channel in channels {
            for value in channel {
                rmsEnergy += Double(value) * Double(value)
            }
            samples += channel.count
        }
        let rms = samples > 0 ? (rmsEnergy / Double(samples)).squareRoot() : 0
        let rmsDBFS = rms > 0 ? 20 * log10(rms) : -Double.infinity
        let samplePeakDBFS = samplePeak > 0 ? 20 * log10(Double(samplePeak)) : -Double.infinity

        let truePeak = AEOversampler4x().truePeak(channels)
        let truePeakDBTP = truePeak > 0 ? 20 * log10(Double(truePeak)) : -Double.infinity

        let envelope = shortTerm.enumerated().compactMap { pair -> Double? in
            let stride = max(1, shortTerm.count / 600)
            return pair.offset % stride == 0 ? pair.element : nil
        }

        return AELoudnessMetrics(
            integratedLUFS: integrated.isFinite ? integrated : absoluteGateLUFS,
            loudnessRangeLU: lra,
            shortTermMaxLUFS: shortTerm.max() ?? integrated,
            momentaryMaxLUFS: momentary.max() ?? integrated,
            samplePeakDBFS: samplePeakDBFS,
            truePeakDBTP: truePeakDBTP,
            crestFactorDB: max(0, samplePeakDBFS - rmsDBFS),
            peakToLoudnessRatioDB: max(0, truePeakDBTP - integrated),
            rmsDBFS: rmsDBFS,
            shortTermEnvelope: envelope
        )
    }
}
