import Foundation

/// UltraLoud's loudness stage: route voicing, a three-band leveler and a look-ahead limiter.
///
/// The bands are split by subtraction (`low = LP(x)`, `mid = LP(x - low)`, `high = rest`), so with
/// every band at unity gain the sum is the input sample for sample and no detail is lost to the
/// crossover. Each band is levelled towards a target loudness with RMS detection and gains that are
/// smoothed in decibels at block rate, which raises quiet passages and holds back loud ones without
/// modulating individual waveform cycles. Peaks are then caught by a look-ahead limiter that starts
/// reducing gain before the transient arrives, and a soft knee rounds off anything left, so the
/// result is much denser than a plain gain boost without the clipping a boosted brickwall produces.
///
/// All storage is allocated once; `process` neither allocates nor locks.
public final class LoudnessMaximizer {
    public static let ceiling: Float = 0.977
    public static let limiterTarget: Float = 1.08
    public static let knee: Float = 0.85
    private static let maxLookahead = 256
    private static let filterCount = 5
    private static let lowSplit = 0
    private static let highSplit = 1
    private static let firstVoicing = 2

    private let coefficients: UnsafeMutablePointer<Float>
    private let state: UnsafeMutablePointer<Float>
    private let engaged: UnsafeMutablePointer<Bool>
    private let delay: UnsafeMutablePointer<Float>
    private var sampleRate: Float = 44_100
    private var voicing: AudioOutputVoicing?
    private var lookahead = 66
    private var writeIndex = 0

    private var envelope: (Float, Float, Float) = (0, 0, 0)
    private var envelopeCoefficient: (Float, Float, Float) = (0, 0, 0)
    private var gainDb: (Float, Float, Float) = (0, 0, 0)
    private var blockStartGain: (Float, Float, Float) = (1, 1, 1)
    private var blockEndGain: (Float, Float, Float) = (1, 1, 1)
    private var attack: (Float, Float, Float) = (0, 0, 0)
    private var release: (Float, Float, Float) = (0, 0, 0)
    private var targets: (Float, Float, Float) = (-1, 1, -3)
    private var blockFrames: Float = 32

    private var limiterGain: Float = 1
    private var limiterAttack: Float = 0
    private var limiterReleaseFast: Float = 0
    private var limiterReleaseSlow: Float = 0
    private var hold = 0
    private var holdFrames = 530

    private static let maxBoostDb: Float = 24
    private static let maxCutDb: Float = 18
    private static let upwardFactor: Float = 0.9
    private static let downwardFactor: Float = 0.6

    public init() {
        coefficients = .allocate(capacity: Self.filterCount * 5)
        state = .allocate(capacity: Self.filterCount * 4)
        engaged = .allocate(capacity: Self.filterCount)
        delay = .allocate(capacity: Self.maxLookahead * 4)
        coefficients.initialize(repeating: 0, count: Self.filterCount * 5)
        state.initialize(repeating: 0, count: Self.filterCount * 4)
        engaged.initialize(repeating: false, count: Self.filterCount)
        delay.initialize(repeating: 0, count: Self.maxLookahead * 4)
        prepare(sampleRate: 44_100)
    }

    deinit {
        coefficients.deallocate()
        state.deallocate()
        engaged.deallocate()
        delay.deallocate()
    }

    public func prepare(sampleRate rate: Float) {
        sampleRate = rate > 8_000 ? rate : 44_100
        lookahead = min(max(Int(sampleRate * 0.0015), 16), Self.maxLookahead - 1)
        func coefficient(_ seconds: Float) -> Float { 1 - exp(-1 / (sampleRate * seconds)) }
        envelopeCoefficient = (coefficient(0.060), coefficient(0.030), coefficient(0.015))
        limiterAttack = 1 - exp(-4 / Float(lookahead))
        holdFrames = max(lookahead, Int(sampleRate * 0.012))
        limiterReleaseFast = coefficient(0.025)
        limiterReleaseSlow = coefficient(0.120)
        Biquad.lowpass(frequency: 180, q: 0.7071, sampleRate: sampleRate, into: coefficients + Self.lowSplit * 5)
        Biquad.lowpass(frequency: 3_200, q: 0.7071, sampleRate: sampleRate, into: coefficients + Self.highSplit * 5)
        engaged[Self.lowSplit] = true
        engaged[Self.highSplit] = true
        voicing = nil
        configure(voicing: .generic)
        reset()
    }

    public func reset() {
        for i in 0..<(Self.filterCount * 4) { state[i] = 0 }
        for i in 0..<(Self.maxLookahead * 4) { delay[i] = 0 }
        envelope = (0, 0, 0)
        gainDb = (0, 0, 0)
        blockStartGain = (1, 1, 1)
        blockEndGain = (1, 1, 1)
        limiterGain = 1
        hold = 0
        writeIndex = 0
    }

    /// Voicing per output: headphones get a fuller low end and a little air on top, the built-in
    /// speaker drops the bass it cannot reproduce so the headroom goes to what it can play.
    public func configure(voicing next: AudioOutputVoicing) {
        guard voicing != next else { return }
        voicing = next
        for i in Self.firstVoicing..<Self.filterCount { engaged[i] = true }
        let a = coefficients + Self.firstVoicing * 5
        let b = a + 5
        let c = b + 5
        switch next {
        case .headphones:
            Biquad.shelf(low: true, frequency: 95, gainDb: 2.5, sampleRate: sampleRate, into: a)
            Biquad.peaking(frequency: 2_800, q: 0.8, gainDb: 2.5, sampleRate: sampleRate, into: b)
            Biquad.shelf(low: false, frequency: 10_000, gainDb: 2, sampleRate: sampleRate, into: c)
            targets = (0, 1.5, -2.5)
        case .builtInSpeaker:
            Biquad.highpass(frequency: 120, q: 0.7071, sampleRate: sampleRate, into: a)
            Biquad.peaking(frequency: 2_800, q: 0.8, gainDb: 2.5, sampleRate: sampleRate, into: b)
            engaged[Self.firstVoicing + 2] = false
            targets = (-10, 2, -2)
        case .generic:
            Biquad.peaking(frequency: 2_800, q: 0.8, gainDb: 1.5, sampleRate: sampleRate, into: b)
            engaged[Self.firstVoicing] = false
            engaged[Self.firstVoicing + 2] = false
            targets = (-1, 1, -3)
        }
    }

    public func beginBlock(frames: Int) {
        blockFrames = Float(max(frames, 1))
        func blockCoefficient(_ seconds: Float) -> Float { 1 - exp(-blockFrames / (sampleRate * seconds)) }
        attack = (blockCoefficient(0.030), blockCoefficient(0.015), blockCoefficient(0.006))
        release = (blockCoefficient(0.350), blockCoefficient(0.250), blockCoefficient(0.150))
        blockStartGain = blockEndGain
        gainDb.0 = Self.smooth(gainDb.0, toward: Self.levelGain(envelope.0, target: targets.0), attack: attack.0, release: release.0)
        gainDb.1 = Self.smooth(gainDb.1, toward: Self.levelGain(envelope.1, target: targets.1), attack: attack.1, release: release.1)
        gainDb.2 = Self.smooth(gainDb.2, toward: Self.levelGain(envelope.2, target: targets.2), attack: attack.2, release: release.2)
        blockEndGain = (powf(10, gainDb.0 / 20), powf(10, gainDb.1 / 20), powf(10, gainDb.2 / 20))
    }

    /// The gain a band needs to sit at its target, with upward gain fading out near silence so
    /// noise floors and fade-outs are never pumped up.
    public static func levelGain(_ meanSquare: Float, target: Float) -> Float {
        let level = 10 * log10f(max(meanSquare, 1e-12))
        let difference = target - level
        if difference > 0 {
            let gate = min(max((level + 62) / 14, 0), 1)
            return min(difference * upwardFactor, maxBoostDb) * gate
        }
        return max(difference * downwardFactor, -maxCutDb)
    }

    @inline(__always)
    private static func smooth(_ value: Float, toward goal: Float, attack: Float, release: Float) -> Float {
        value + (goal - value) * (goal < value ? attack : release)
    }

    @inline(__always)
    private func filter(_ x: Float, _ index: Int, _ channel: Int) -> Float {
        let c = coefficients + index * 5
        let s = state + index * 4 + channel * 2
        let y = c[0] * x + s[0]
        s[0] = c[1] * x - c[3] * y + s[1]
        s[1] = c[2] * x - c[4] * y
        return y
    }

    @inline(__always)
    public static func softClip(_ x: Float, knee: Float = knee, ceiling: Float = ceiling) -> Float {
        let magnitude = abs(x)
        if magnitude <= knee { return x }
        let y = knee + (ceiling - knee) * tanhf((magnitude - knee) / (ceiling - knee))
        return x < 0 ? -y : y
    }

    /// Processes one stereo frame. On return `left`/`right` hold the input delayed by the
    /// look-ahead (so a dry mix stays time-aligned) and `wetLeft`/`wetRight` the maximized frame.
    @inline(__always)
    public func process(_ left: inout Float, _ right: inout Float, wetLeft: inout Float, wetRight: inout Float, index: Int) {
        var l = left
        var r = right
        for f in Self.firstVoicing..<Self.filterCount where engaged[f] {
            l = filter(l, f, 0)
            r = filter(r, f, 1)
        }
        let lowL = filter(l, Self.lowSplit, 0)
        let lowR = filter(r, Self.lowSplit, 1)
        let restL = l - lowL
        let restR = r - lowR
        let midL = filter(restL, Self.highSplit, 0)
        let midR = filter(restR, Self.highSplit, 1)
        let highL = restL - midL
        let highR = restR - midR

        envelope.0 += (max(lowL * lowL, lowR * lowR) - envelope.0) * envelopeCoefficient.0
        envelope.1 += (max(midL * midL, midR * midR) - envelope.1) * envelopeCoefficient.1
        envelope.2 += (max(highL * highL, highR * highR) - envelope.2) * envelopeCoefficient.2

        let t = Float(index + 1) / blockFrames
        let g0 = blockStartGain.0 + (blockEndGain.0 - blockStartGain.0) * t
        let g1 = blockStartGain.1 + (blockEndGain.1 - blockStartGain.1) * t
        let g2 = blockStartGain.2 + (blockEndGain.2 - blockStartGain.2) * t
        let levelledL = lowL * g0 + midL * g1 + highL * g2
        let levelledR = lowR * g0 + midR * g1 + highR * g2

        let peak = max(abs(levelledL), abs(levelledR))
        let wanted = peak > Self.limiterTarget ? Self.limiterTarget / peak : 1
        if wanted < limiterGain {
            limiterGain += (wanted - limiterGain) * limiterAttack
            hold = holdFrames
        } else if hold > 0 {
            hold -= 1
        } else {
            let k = limiterGain < 0.7 ? limiterReleaseSlow : limiterReleaseFast
            limiterGain += (wanted - limiterGain) * k
        }

        let size = Self.maxLookahead
        let read = (writeIndex + size - lookahead) % size
        let delayedWetL = delay[read]
        let delayedWetR = delay[size + read]
        let delayedDryL = delay[2 * size + read]
        let delayedDryR = delay[3 * size + read]
        delay[writeIndex] = levelledL
        delay[size + writeIndex] = levelledR
        delay[2 * size + writeIndex] = left
        delay[3 * size + writeIndex] = right
        writeIndex = (writeIndex + 1) % size

        wetLeft = Self.softClip(delayedWetL * limiterGain)
        wetRight = Self.softClip(delayedWetR * limiterGain)
        left = delayedDryL
        right = delayedDryR
    }
}
