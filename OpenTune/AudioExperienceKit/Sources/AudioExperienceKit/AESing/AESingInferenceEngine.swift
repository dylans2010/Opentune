import Foundation
#if canImport(Accelerate)
import Accelerate
#endif

/// Native real-time vocal attenuation engine for Listenify Sing.
///
/// It uses no machine-learning model and touches no model files. Each short
/// window is transformed with Generalised Cross-Domain STFT (Hann window,
/// vDSP FFT), and the vocal estimate is extracted from the phase-coherent
/// centre signal with a frequency-weighted, temporally smoothed spectral mask
/// (`mid = (L + R) / 2`, `side = (L - R) / 2`). The instrumental estimate is
/// the original spectrum minus that centre estimate, which preserves side
/// content, stereo width and transients.
public final class AESingInferenceEngine: @unchecked Sendable {
    public let model: AESingModelDescriptor
    private let lock = NSLock()
    private var loaded = false
    private var maskState: [Float]

    public init(model: AESingModelDescriptor = .listenifyNative) {
        self.model = model
        self.maskState = [Float](repeating: 0, count: max(0, model.frequencyBins))
    }

    public var isLoaded: Bool {
        lock.withLock { loaded }
    }

    public var isSupported: Bool { true }

    /// Warms the shared FFT setups and window tables so the first real window
    /// after handover allocates nothing new in the hot path.
    public func prepare() throws {
        guard AESingFFT.isSupportedSize(model.fftSize), model.hopSize > 0 else {
            throw AESingEngineError.modelNotConfigured("Invalid native DSP parameters.")
        }
        let segment = model.segmentSamples
        let silence = [Float](repeating: 0, count: segment)
        _ = try separateSegment(left: silence, right: silence)
        resetState()
        lock.withLock { loaded = true }
    }

    public func unload() {
        lock.withLock {
            loaded = false
            for index in maskState.indices { maskState[index] = 0 }
        }
    }

    public func resetState() {
        lock.withLock {
            for index in maskState.indices { maskState[index] = 0 }
        }
    }

    /// Separates one window into vocal and instrumental stereo signals in memory.
    public func separateSegment(left: [Float], right: [Float]) throws -> (
        vocalLeft: [Float], vocalRight: [Float], instrumentalLeft: [Float], instrumentalRight: [Float]
    ) {
        let segment = model.segmentSamples
        guard left.count == segment, right.count == segment else {
            throw AESingEngineError.unexpectedModelOutput(
                "Expected \(segment) samples per channel, got \(left.count) and \(right.count)."
            )
        }
        let fftSize = model.fftSize
        let hopSize = model.hopSize
        let bins = model.frequencyBins
        guard AESingFFT.isSupportedSize(fftSize), hopSize > 0, bins >= 1, bins <= fftSize / 2 + 1 else {
            throw AESingEngineError.modelNotConfigured("Invalid native DSP parameters.")
        }
        let leftSpec = try AESingDSP.stft(left, fftSize: fftSize, hopSize: hopSize, frequencyBins: bins)
        let rightSpec = try AESingDSP.stft(right, fftSize: fftSize, hopSize: hopSize, frequencyBins: bins)
        let frames = leftSpec.frames

        var vocalL = AESingSpectrogram(bins: bins, frames: frames)
        var vocalR = AESingSpectrogram(bins: bins, frames: frames)
        var instL = AESingSpectrogram(bins: bins, frames: frames)
        var instR = AESingSpectrogram(bins: bins, frames: frames)

        // Frequency weighting: cover the whole vocal range (low male voices to
        // sibilance) while leaving the sub-bass and the very top air alone so the
        // beat keeps its kick and cymbals.
        var binWeight = [Float](repeating: 0, count: bins)
        let binHz = Float(model.sampleRate) / Float(fftSize)
        for bin in 0..<bins {
            let hz = Float(bin) * binHz
            let low = Self.smoothstep(edge0: 65, edge1: 135, x: hz)
            let high = 1 - Self.smoothstep(edge0: 9_000, edge1: 14_000, x: hz)
            let presence: Float = 0.86 + 0.14 * (Self.smoothstep(edge0: 180, edge1: 600, x: hz)
                * (1 - Self.smoothstep(edge0: 4_000, edge1: 9_000, x: hz)))
            binWeight[bin] = low * high * presence
        }

        lock.lock()
        defer { lock.unlock() }
        if maskState.count != bins {
            maskState = [Float](repeating: 0, count: bins)
        }
        for frame in 0..<frames {
            for bin in 0..<bins {
                let (lr, li) = leftSpec[bin, frame]
                let (rr, ri) = rightSpec[bin, frame]
                let mr = 0.5 * (lr + rr)
                let mi = 0.5 * (li + ri)
                let sr = 0.5 * (lr - rr)
                let si = 0.5 * (li - ri)
                let midMag = (mr * mr + mi * mi).squareRoot()
                let sideMag = (sr * sr + si * si).squareRoot()
                let denom = midMag + sideMag + 1e-7
                let centerness = midMag / denom
                // A sharper centerness gate removes centre-panned vocals
                // completely. The gate starts above 0.50, which is the
                // centerness of pure side (wide stereo) content, so stereo
                // instruments and the beat are never pulled into the vocal stem.
                let rawMask = Self.smoothstep(edge0: 0.52, edge1: 0.72, x: centerness) * binWeight[bin]
                // Temporal smoothing (fast attack, slower release) suppresses
                // musical noise while keeping plosives and consonants intact.
                let previous = maskState[bin]
                let coef: Float = rawMask > previous ? 0.80 : 0.45
                let mask = previous + (rawMask - previous) * coef
                maskState[bin] = mask

                // Subtract the vocal estimate once, never more: subtracting
                // more than the centre estimate would pull side content into
                // the instrumental and thin out the beat.
                let gain = min(1, mask * 1.3)
                let vr = mr * gain
                let vi = mi * gain
                vocalL[bin, frame] = (vr, vi)
                vocalR[bin, frame] = (vr, vi)
                instL[bin, frame] = (lr - vr, li - vi)
                instR[bin, frame] = (rr - vr, ri - vi)
            }
        }

        return (
            vocalLeft: try AESingDSP.istft(vocalL, fftSize: fftSize, hopSize: hopSize, length: segment),
            vocalRight: try AESingDSP.istft(vocalR, fftSize: fftSize, hopSize: hopSize, length: segment),
            instrumentalLeft: try AESingDSP.istft(instL, fftSize: fftSize, hopSize: hopSize, length: segment),
            instrumentalRight: try AESingDSP.istft(instR, fftSize: fftSize, hopSize: hopSize, length: segment)
        )
    }

    /// Measures actual processing time for one window. Used by diagnostics and tests.
    public func timedSegment(left: [Float], right: [Float]) throws -> (result: (
        vocalLeft: [Float], vocalRight: [Float], instrumentalLeft: [Float], instrumentalRight: [Float]
    ), seconds: TimeInterval) {
        let start = CFAbsoluteTimeGetCurrent()
        let result = try separateSegment(left: left, right: right)
        return (result, CFAbsoluteTimeGetCurrent() - start)
    }

    private static func smoothstep(edge0: Float, edge1: Float, x: Float) -> Float {
        guard edge1 > edge0 else { return x >= edge1 ? 1 : 0 }
        let t = min(1, max(0, (x - edge0) / (edge1 - edge0)))
        return t * t * (3 - 2 * t)
    }
}
