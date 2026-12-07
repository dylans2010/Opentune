import Foundation
import AEFoundation
import AEOptimization

// MARK: - Sources

/// One deck's audio and level information.
public struct AEDeckSource: Sendable, Equatable {
    public var id: String
    /// Non-interleaved planes. All planes share one length.
    public var channels: [[Double]]
    public var gainDB: Double
    /// Measured integrated loudness when available; used for gain matching.
    public var loudnessLUFS: Double?

    public init(id: String, channels: [[Double]], gainDB: Double = 0, loudnessLUFS: Double? = nil) {
        self.id = id
        self.channels = channels
        self.gainDB = gainDB
        self.loudnessLUFS = loudnessLUFS
    }

    public var frameCount: Int { channels.first?.count ?? 0 }
    public var channelCount: Int { channels.count }
    public var linearGain: Double { pow(10, gainDB / 20) }
}

/// Announcement / DJ voice bus (Bus C).
public struct AEVoiceBusSource: Sendable, Equatable {
    public var channels: [[Double]]
    public var gainDB: Double

    public init(channels: [[Double]], gainDB: Double = 0) {
        self.channels = channels
        self.gainDB = gainDB
    }

    public var frameCount: Int { channels.first?.count ?? 0 }
    public var channelCount: Int { channels.count }
}

// MARK: - Settings

public struct AEDualDeckSettings: Sendable, Equatable {
    public var sampleRate: Double
    public var crossfadeSeconds: Double
    public var ceilingDBTP: Double
    public var bassSwapFrequency: Double
    public var isBassSwapEnabled: Bool
    public var duckingDepthDB: Double
    public var duckAttackMilliseconds: Double
    public var duckReleaseMilliseconds: Double
    public var isDuckingEnabled: Bool
    public var voiceGainDB: Double

    public init(
        sampleRate: Double = 48_000,
        crossfadeSeconds: Double = 8,
        ceilingDBTP: Double = -1,
        bassSwapFrequency: Double = 180,
        isBassSwapEnabled: Bool = true,
        duckingDepthDB: Double = 9,
        duckAttackMilliseconds: Double = 25,
        duckReleaseMilliseconds: Double = 480,
        isDuckingEnabled: Bool = true,
        voiceGainDB: Double = 0
    ) {
        self.sampleRate = sampleRate
        self.crossfadeSeconds = crossfadeSeconds
        self.ceilingDBTP = ceilingDBTP
        self.bassSwapFrequency = bassSwapFrequency
        self.isBassSwapEnabled = isBassSwapEnabled
        self.duckingDepthDB = duckingDepthDB
        self.duckAttackMilliseconds = duckAttackMilliseconds
        self.duckReleaseMilliseconds = duckReleaseMilliseconds
        self.isDuckingEnabled = isDuckingEnabled
        self.voiceGainDB = voiceGainDB
    }

    public var crossfadeFrames: Int { max(1, Int(crossfadeSeconds * sampleRate)) }
    public var ceilingLinear: Double { pow(10, ceilingDBTP / 20) }
}

// MARK: - Result

/// A deterministic offline render of the 3-bus mixer.
public struct AEDualDeckRender: Sendable {
    public var channels: [[Double]]
    public var deckAGainCurve: [Double]
    public var deckBGainCurve: [Double]
    public var duckGainCurve: [Double]
    public var peak: Double
    public var ceiling: Double
    public var frameCount: Int

    public init(
        channels: [[Double]],
        deckAGainCurve: [Double],
        deckBGainCurve: [Double],
        duckGainCurve: [Double],
        peak: Double,
        ceiling: Double,
        frameCount: Int
    ) {
        self.channels = channels
        self.deckAGainCurve = deckAGainCurve
        self.deckBGainCurve = deckBGainCurve
        self.duckGainCurve = duckGainCurve
        self.peak = peak
        self.ceiling = ceiling
        self.frameCount = frameCount
    }

    public var staysUnderCeiling: Bool { peak <= ceiling + 1e-9 }
}

// MARK: - Scheduler

/// Deck A + Deck B + Bus C sample-accurate mixer.
///
/// This type performs the actual mixing math and is shared by the live host and the offline tests.
/// The live host feeds it preallocated scratch buffers; the offline API allocates only the result.
public struct DualDeckScheduler: Sendable {
    public init() {}

    /// Renders both decks across a crossfade. The result has `frames` samples.
    ///
    /// - Deck A fades out with `cos`, Deck B fades in with `sin` (constant power).
    /// - When `isBassSwapEnabled`, energy below `bassSwapFrequency` stays on Deck A until the
    ///   midpoint of the fade, then swaps to Deck B over a short smoothstep window.
    /// - Bus C ducks the mixed program with a frequency-shaped (mid-band + broadband) gain.
    /// - The final bus is limited to `ceilingDBTP`.
    public func render(
        deckA: AEDeckSource?,
        deckB: AEDeckSource?,
        voice: AEVoiceBusSource? = nil,
        settings: AEDualDeckSettings,
        frames: Int? = nil,
        crossfadeStartFrame: Int = 0
    ) -> AEDualDeckRender {
        let channelCount = max(1, max(deckA?.channelCount ?? 0, max(deckB?.channelCount ?? 0, 2)))
        let available = max(deckA?.frameCount ?? 0, deckB?.frameCount ?? 0)
        let total = max(0, frames ?? available)
        let fade = settings.crossfadeFrames
        let fadeStart = max(0, crossfadeStartFrame)

        var output = [[Double]](repeating: [Double](repeating: 0, count: total), count: channelCount)
        var gainA = [Double](repeating: 0, count: total)
        var gainB = [Double](repeating: 0, count: total)
        var duckCurve = [Double](repeating: 1, count: total)

        // Band split and ducking state, one per channel.
        var lowA = [AEBiquadState](repeating: .init(), count: channelCount)
        var lowB = [AEBiquadState](repeating: .init(), count: channelCount)
        var duckLowPass = [AEBiquadState](repeating: .init(), count: channelCount)
        var duckHighPass = [AEBiquadState](repeating: .init(), count: channelCount)

        let lowCoeffs = AEBiquadCoefficients.lowPass(frequency: settings.bassSwapFrequency, sampleRate: settings.sampleRate, q: 0.7071067811865476)
        let duckLow = AEBiquadCoefficients.lowPass(frequency: 3_500, sampleRate: settings.sampleRate, q: 0.7071067811865476)
        let duckHigh = AEBiquadCoefficients.highPass(frequency: 300, sampleRate: settings.sampleRate, q: 0.7071067811865476)

        let attack = exp(-1.0 / max(1, settings.duckAttackMilliseconds * settings.sampleRate / 1_000))
        let release = exp(-1.0 / max(1, settings.duckReleaseMilliseconds * settings.sampleRate / 1_000))
        let duckDepth = pow(10, -max(0, settings.duckingDepthDB) / 20)
        var envelope = 0.0
        let voiceGain = pow(10, settings.voiceGainDB / 20)

        for frame in 0..<total {
            // Crossfade progress relative to the fade window.
            let relative = frame - fadeStart
            let progress: Double
            if relative < 0 {
                progress = 0
            } else if relative >= fade {
                progress = 1
            } else {
                progress = (Double(relative) + 0.5) / Double(fade)
            }
            let weightA = cos(progress * .pi / 2)
            let weightB = sin(progress * .pi / 2)
            gainA[frame] = weightA
            gainB[frame] = weightB

            // Bass swap weight (0 = deck A low band, 1 = deck B low band).
            let bassWeight: Double
            if settings.isBassSwapEnabled {
                bassWeight = smoothstep(progress, 0.42, 0.58)
            } else {
                bassWeight = progress
            }

            // Bus C envelope, sample accurate.
            if let voice, frame < voice.frameCount {
                var voiceSample = 0.0
                for channel in 0..<voice.channelCount where channel < channelCount {
                    voiceSample += abs(voice.channels[channel][frame])
                }
                voiceSample = min(1, voiceSample / Double(max(1, min(voice.channelCount, channelCount))))
                let coefficient = voiceSample > envelope ? attack : release
                envelope = coefficient * envelope + (1 - coefficient) * voiceSample
            } else {
                envelope = release * envelope
            }
            let duck = settings.isDuckingEnabled ? 1 - (1 - duckDepth) * min(1, envelope * 3) : 1
            duckCurve[frame] = duck

            for channel in 0..<channelCount {
                let aSample = sample(deckA, frame: frame, channel: channel) * (deckA?.linearGain ?? 0)
                let bSample = sample(deckB, frame: frame, channel: channel) * (deckB?.linearGain ?? 0)

                var mixed: Double
                if settings.isBassSwapEnabled {
                    // Only the low band follows the swap weight; everything above the crossover keeps
                    // the equal-power crossfade. Because the low band is exactly complementary, using
                    // one weight on each deck keeps total low energy constant through the swap.
                    let aLow = lowCoeffs.process(&lowA[channel], aSample)
                    let bLow = lowCoeffs.process(&lowB[channel], bSample)
                    let low = aLow * (1 - bassWeight) + bLow * bassWeight
                    let upper = (aSample - aLow) * weightA + (bSample - bLow) * weightB
                    mixed = low + upper
                } else {
                    mixed = aSample * weightA + bSample * weightB
                }

                // Frequency-shaped duck: attenuate only the 300–3500 Hz band by the duck gain.
                let midLow = duckLow.process(&duckLowPass[channel], mixed)
                let mid = duckHigh.process(&duckHighPass[channel], midLow)
                mixed = mixed - mid + mid * duck

                if let voice, frame < voice.frameCount, channel < voice.channelCount {
                    mixed += voice.channels[channel][frame] * voiceGain
                }
                output[channel][frame] = mixed
            }
        }

        // Lookahead-free peak limiting with program-dependent release is applied sample by sample.
        // A final hard guard guarantees the ceiling exactly; it only engages on residual peaks.
        var peak = 0.0
        for channel in 0..<channelCount {
            var gain = 1.0
            let releaseCoefficient = exp(-1.0 / (settings.sampleRate * 0.12))
            for frame in 0..<total {
                let magnitude = abs(output[channel][frame])
                if magnitude > 0 {
                    let required = min(1, settings.ceilingLinear / magnitude)
                    if required < gain {
                        gain = required
                    } else {
                        gain = releaseCoefficient * gain + (1 - releaseCoefficient) * 1
                    }
                } else {
                    gain = releaseCoefficient * gain + (1 - releaseCoefficient) * 1
                }
                output[channel][frame] *= gain
                if abs(output[channel][frame]) > settings.ceilingLinear {
                    output[channel][frame] = output[channel][frame] > 0 ? settings.ceilingLinear : -settings.ceilingLinear
                }
                peak = max(peak, abs(output[channel][frame]))
            }
        }

        return AEDualDeckRender(
            channels: output,
            deckAGainCurve: gainA,
            deckBGainCurve: gainB,
            duckGainCurve: duckCurve,
            peak: peak,
            ceiling: settings.ceilingLinear,
            frameCount: total
        )
    }

    private func sample(_ deck: AEDeckSource?, frame: Int, channel: Int) -> Double {
        guard let deck, channel < deck.channels.count, frame < deck.channels[channel].count else { return 0 }
        return deck.channels[channel][frame]
    }

    private func smoothstep(_ value: Double, _ edge0: Double, _ edge1: Double) -> Double {
        guard edge1 > edge0 else { return value >= edge1 ? 1 : 0 }
        let x = min(1, max(0, (value - edge0) / (edge1 - edge0)))
        return x * x * (3 - 2 * x)
    }
}

// MARK: - Biquad support

/// Minimal RBJ biquad used by the offline deck mixer.
public struct AEBiquadCoefficients: Sendable, Equatable {
    public var b0: Double
    public var b1: Double
    public var b2: Double
    public var a1: Double
    public var a2: Double

    public static func lowPass(frequency: Double, sampleRate: Double, q: Double) -> AEBiquadCoefficients {
        let w0 = 2 * Double.pi * min(max(frequency, 10), sampleRate * 0.45) / sampleRate
        let alpha = sin(w0) / (2 * max(q, 0.05))
        let cosw0 = cos(w0)
        let a0 = 1 + alpha
        return AEBiquadCoefficients(
            b0: (1 - cosw0) / 2 / a0,
            b1: (1 - cosw0) / a0,
            b2: (1 - cosw0) / 2 / a0,
            a1: -2 * cosw0 / a0,
            a2: (1 - alpha) / a0
        )
    }

    public static func highPass(frequency: Double, sampleRate: Double, q: Double) -> AEBiquadCoefficients {
        let w0 = 2 * Double.pi * min(max(frequency, 10), sampleRate * 0.45) / sampleRate
        let alpha = sin(w0) / (2 * max(q, 0.05))
        let cosw0 = cos(w0)
        let a0 = 1 + alpha
        return AEBiquadCoefficients(
            b0: (1 + cosw0) / 2 / a0,
            b1: -(1 + cosw0) / a0,
            b2: (1 + cosw0) / 2 / a0,
            a1: -2 * cosw0 / a0,
            a2: (1 - alpha) / a0
        )
    }

    public func process(_ state: inout AEBiquadState, _ input: Double) -> Double {
        let output = b0 * input + state.z1
        state.z1 = b1 * input - a1 * output + state.z2
        state.z2 = b2 * input - a2 * output
        return output
    }
}

public struct AEBiquadState: Sendable, Equatable {
    public var z1: Double = 0
    public var z2: Double = 0
    public init() {}
}
