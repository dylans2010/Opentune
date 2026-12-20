import Foundation
#if canImport(Accelerate)
import Accelerate
#endif

#if canImport(Accelerate)
private final class AEAESingFFTSetupCache: @unchecked Sendable {
    static let shared = AEAESingFFTSetupCache()
    private let lock = NSLock()
    private var setups: [Int: FFTSetup] = [:]

    deinit {
        for setup in setups.values {
            vDSP_destroy_fftsetup(setup)
        }
    }

    func setup(forLog2N log2n: Int) -> FFTSetup? {
        lock.lock()
        defer { lock.unlock() }
        if let existing = setups[log2n] {
            return existing
        }
        guard let created = vDSP_create_fftsetup(vDSP_Length(log2n), FFTRadix(kFFTRadix2)) else {
            return nil
        }
        setups[log2n] = created
        return created
    }
}

/// Caches composite-length complex DFT setups (6144 = 2^11 x 3) so the model STFT/ISTFT
/// runs on Accelerate instead of the slow pure-Swift Bluestein fallback.
private final class AESingDFTSetupCache: @unchecked Sendable {
    static let shared = AESingDFTSetupCache()
    private let lock = NSLock()
    private var setups: [Int: (forward: vDSP_DFT_Setup, inverse: vDSP_DFT_Setup)] = [:]

    deinit {
        for pair in setups.values {
            vDSP_DFT_DestroySetup(pair.forward)
            vDSP_DFT_DestroySetup(pair.inverse)
        }
    }

    func setups(for n: Int) -> (forward: vDSP_DFT_Setup, inverse: vDSP_DFT_Setup)? {
        lock.lock()
        defer { lock.unlock() }
        if let existing = setups[n] { return existing }
        guard let forward = vDSP_DFT_zop_CreateSetup(nil, vDSP_Length(n), .FORWARD),
              let inverse = vDSP_DFT_zop_CreateSetup(nil, vDSP_Length(n), .INVERSE) else {
            return nil
        }
        let pair = (forward, inverse)
        setups[n] = pair
        return pair
    }
}
#endif

private final class AESingWindowCache: @unchecked Sendable {
    static let shared = AESingWindowCache()
    private let lock = NSLock()
    private var windows: [Int: [Float]] = [:]

    func window(size: Int) -> [Float] {
        lock.lock()
        defer { lock.unlock() }
        if let existing = windows[size] { return existing }
        let created = (0..<size).map { n in
            0.5 - 0.5 * cos(2 * Float.pi * Float(n) / Float(size))
        }
        windows[size] = created
        return created
    }
}

private struct AESingBluesteinPlan: Sendable {
    let n: Int
    let m: Int
    let chirpReal: [Float]
    let chirpImag: [Float]
    let kernelReal: [Float]
    let kernelImag: [Float]

    init(n: Int) {
        self.n = n
        var m = 1
        while m < 2 * n - 1 { m <<= 1 }
        self.m = m
        var chirpReal = [Float](repeating: 0, count: n)
        var chirpImag = [Float](repeating: 0, count: n)
        for k in 0..<n {
            let theta = Double.pi * Double(k * k) / Double(n)
            chirpReal[k] = Float(cos(theta))
            chirpImag[k] = Float(-sin(theta))
        }
        self.chirpReal = chirpReal
        self.chirpImag = chirpImag
        var kernelReal = [Float](repeating: 0, count: m)
        var kernelImag = [Float](repeating: 0, count: m)
        for k in 0..<n {
            let theta = Double.pi * Double(k * k) / Double(n)
            let c = Float(cos(theta))
            let s = Float(sin(theta))
            kernelReal[k] = c
            kernelImag[k] = s
            if k > 0 {
                kernelReal[m - k] = c
                kernelImag[m - k] = s
            }
        }
        AESingFFT.transformRadix2(real: &kernelReal, imag: &kernelImag, inverse: false)
        self.kernelReal = kernelReal
        self.kernelImag = kernelImag
    }
}

private final class AESingBluesteinPlanCache: @unchecked Sendable {
    static let shared = AESingBluesteinPlanCache()
    private let lock = NSLock()
    private var plans: [Int: AESingBluesteinPlan] = [:]

    func plan(for n: Int) -> AESingBluesteinPlan {
        lock.lock()
        defer { lock.unlock() }
        if let existing = plans[n] {
            return existing
        }
        let created = AESingBluesteinPlan(n: n)
        plans[n] = created
        return created
    }
}

enum AESingFFT {
    static let maxSupportedSize = 65_536

    static func isSupportedSize(_ n: Int) -> Bool {
        n >= 1 && n <= maxSupportedSize
    }

    static func isPowerOfTwo(_ n: Int) -> Bool {
        n > 0 && (n & (n - 1)) == 0
    }

    static func transform(real: inout [Float], imag: inout [Float], inverse: Bool) throws {
        let n = real.count
        guard n == imag.count, isSupportedSize(n) else {
            throw AESingEngineError.modelNotConfigured(
                "Unsupported FFT size \(n) (supported: 1...\(maxSupportedSize), real/imag must match)."
            )
        }
        if isPowerOfTwo(n) {
            transformRadix2(real: &real, imag: &imag, inverse: inverse)
            return
        }
        #if canImport(Accelerate)
        if let setups = AESingDFTSetupCache.shared.setups(for: n) {
            try transformComposite(real: &real, imag: &imag, inverse: inverse, setup: inverse ? setups.inverse : setups.forward)
            return
        }
        #endif
        try transformBluestein(real: &real, imag: &imag, inverse: inverse)
    }

    #if canImport(Accelerate)
    private static func transformComposite(real: inout [Float], imag: inout [Float], inverse: Bool, setup: vDSP_DFT_Setup) throws {
        let n = real.count
        var outReal = [Float](repeating: 0, count: n)
        var outImag = [Float](repeating: 0, count: n)
        real.withUnsafeBufferPointer { realBuf in
            imag.withUnsafeBufferPointer { imagBuf in
                guard let rBase = realBuf.baseAddress, let iBase = imagBuf.baseAddress else { return }
                vDSP_DFT_Execute(setup, rBase, iBase, &outReal, &outImag)
            }
        }
        if inverse {
            var scale = 1 / Float(n)
            outReal.withUnsafeMutableBufferPointer { buf in
                if let base = buf.baseAddress { vDSP_vsmul(base, 1, &scale, base, 1, vDSP_Length(n)) }
            }
            outImag.withUnsafeMutableBufferPointer { buf in
                if let base = buf.baseAddress { vDSP_vsmul(base, 1, &scale, base, 1, vDSP_Length(n)) }
            }
        }
        real = outReal
        imag = outImag
    }
    #endif

    static func transformRadix2(real: inout [Float], imag: inout [Float], inverse: Bool) {
        let n = real.count
        #if canImport(Accelerate)
        let log2n = n.trailingZeroBitCount
        if log2n > 0, let setup = AEAESingFFTSetupCache.shared.setup(forLog2N: log2n) {
            let direction = FFTDirection(inverse ? kFFTDirection_Inverse : kFFTDirection_Forward)
            real.withUnsafeMutableBufferPointer { realBuf in
                imag.withUnsafeMutableBufferPointer { imagBuf in
                    guard let realBase = realBuf.baseAddress, let imagBase = imagBuf.baseAddress else { return }
                    var split = DSPSplitComplex(realp: realBase, imagp: imagBase)
                    vDSP_fft_zip(setup, &split, 1, vDSP_Length(log2n), direction)
                    if inverse {
                        var scale = 1.0 / Float(n)
                        vDSP_vsmul(realBase, 1, &scale, realBase, 1, vDSP_Length(n))
                        vDSP_vsmul(imagBase, 1, &scale, imagBase, 1, vDSP_Length(n))
                    }
                }
            }
            return
        }
        if n == 1 { return }
        #endif
        var j = 0
        for i in 1..<n {
            var bit = n >> 1
            while j & bit != 0 {
                j ^= bit
                bit >>= 1
            }
            j ^= bit
            if i < j {
                real.swapAt(i, j)
                imag.swapAt(i, j)
            }
        }
        var length = 2
        while length <= n {
            let angle = (inverse ? 2 : -2) * Float.pi / Float(length)
            let wReal = cos(angle)
            let wImag = sin(angle)
            var i = 0
            while i < n {
                var wr: Float = 1
                var wi: Float = 0
                for k in 0..<(length / 2) {
                    let evenR = real[i + k]
                    let evenI = imag[i + k]
                    let oddR = real[i + k + length / 2]
                    let oddI = imag[i + k + length / 2]
                    let tR = oddR * wr - oddI * wi
                    let tI = oddR * wi + oddI * wr
                    real[i + k] = evenR + tR
                    imag[i + k] = evenI + tI
                    real[i + k + length / 2] = evenR - tR
                    imag[i + k + length / 2] = evenI - tI
                    let nextWR = wr * wReal - wi * wImag
                    wi = wr * wImag + wi * wReal
                    wr = nextWR
                }
                i += length
            }
            length <<= 1
        }
        if inverse {
            let scale = 1 / Float(n)
            for i in 0..<n {
                real[i] *= scale
                imag[i] *= scale
            }
        }
    }

    private static func transformBluestein(real: inout [Float], imag: inout [Float], inverse: Bool) throws {
        let n = real.count
        if inverse {
            for i in 0..<n { imag[i] = -imag[i] }
            try transformBluesteinForward(real: &real, imag: &imag)
            let scale = 1 / Float(n)
            for i in 0..<n {
                real[i] *= scale
                imag[i] = -imag[i] * scale
            }
            return
        }
        try transformBluesteinForward(real: &real, imag: &imag)
    }

    private static func transformBluesteinForward(real: inout [Float], imag: inout [Float]) throws {
        let n = real.count
        let plan = AESingBluesteinPlanCache.shared.plan(for: n)
        let m = plan.m
        var aReal = [Float](repeating: 0, count: m)
        var aImag = [Float](repeating: 0, count: m)
        for i in 0..<n {
            let xr = real[i], xi = imag[i]
            let cr = plan.chirpReal[i], ci = plan.chirpImag[i]
            aReal[i] = xr * cr - xi * ci
            aImag[i] = xr * ci + xi * cr
        }
        transformRadix2(real: &aReal, imag: &aImag, inverse: false)
        for i in 0..<m {
            let ar = aReal[i], ai = aImag[i]
            let kr = plan.kernelReal[i], ki = plan.kernelImag[i]
            aReal[i] = ar * kr - ai * ki
            aImag[i] = ar * ki + ai * kr
        }
        transformRadix2(real: &aReal, imag: &aImag, inverse: true)
        for i in 0..<n {
            let cr = plan.chirpReal[i], ci = plan.chirpImag[i]
            let xr = aReal[i], xi = aImag[i]
            real[i] = xr * cr - xi * ci
            imag[i] = xr * ci + xi * cr
        }
    }
}

struct AESingSpectrogram: Sendable {
    var bins: Int
    var frames: Int
    var real: [Float]
    var imag: [Float]

    init(bins: Int, frames: Int) {
        let safeBins = max(0, bins)
        let safeFrames = max(0, frames)
        self.bins = safeBins
        self.frames = safeFrames
        self.real = [Float](repeating: 0, count: safeBins * safeFrames)
        self.imag = [Float](repeating: 0, count: safeBins * safeFrames)
    }

    subscript(bin: Int, frame: Int) -> (real: Float, imag: Float) {
        get { (real[frame * bins + bin], imag[frame * bins + bin]) }
        set {
            real[frame * bins + bin] = newValue.real
            imag[frame * bins + bin] = newValue.imag
        }
    }
}

enum AESingDSP {
    static func hannWindow(size: Int) -> [Float] {
        guard size > 0 else { return [] }
        return AESingWindowCache.shared.window(size: size)
    }

    private static func reflectIndex(_ index: Int, count: Int) -> Int {
        guard count > 1 else { return 0 }
        let period = 2 * count - 2
        var i = index % period
        if i < 0 { i += period }
        return i < count ? i : period - i
    }

    static func stft(_ samples: [Float], fftSize: Int, hopSize: Int, frequencyBins: Int? = nil) throws -> AESingSpectrogram {
        guard AESingFFT.isSupportedSize(fftSize), hopSize > 0 else {
            throw AESingEngineError.modelNotConfigured("Unsupported STFT parameters (fftSize: \(fftSize), hopSize: \(hopSize)).")
        }
        let fullBins = fftSize / 2 + 1
        let bins = frequencyBins ?? fullBins
        guard bins >= 1, bins <= fullBins else {
            throw AESingEngineError.modelNotConfigured("Invalid frequency bin count \(bins) for fftSize \(fftSize).")
        }
        let frames = 1 + samples.count / hopSize
        var out = AESingSpectrogram(bins: bins, frames: frames)
        let window = hannWindow(size: fftSize)
        let pad = fftSize / 2
        var real = [Float](repeating: 0, count: fftSize)
        var imag = [Float](repeating: 0, count: fftSize)
        for frame in 0..<frames {
            let center = frame * hopSize
            let startIdx = center - pad
            let endIdx = startIdx + fftSize
            #if canImport(Accelerate)
            if startIdx >= 0, endIdx <= samples.count {
                samples.withUnsafeBufferPointer { sampleBuf in
                    window.withUnsafeBufferPointer { winBuf in
                        real.withUnsafeMutableBufferPointer { realBuf in
                            imag.withUnsafeMutableBufferPointer { imagBuf in
                                guard let sBase = sampleBuf.baseAddress,
                                      let wBase = winBuf.baseAddress,
                                      let rBase = realBuf.baseAddress,
                                      let iBase = imagBuf.baseAddress else { return }
                                vDSP_vmul(sBase.advanced(by: startIdx), 1, wBase, 1, rBase, 1, vDSP_Length(fftSize))
                                vDSP_vclr(iBase, 1, vDSP_Length(fftSize))
                            }
                        }
                    }
                }
            } else {
                for n in 0..<fftSize {
                    let index = startIdx + n
                    let value: Float = samples.isEmpty ? 0 : samples[reflectIndex(index, count: samples.count)]
                    real[n] = value * window[n]
                    imag[n] = 0
                }
            }
            #else
            for n in 0..<fftSize {
                let index = startIdx + n
                let value: Float = samples.isEmpty ? 0 : samples[reflectIndex(index, count: samples.count)]
                real[n] = value * window[n]
                imag[n] = 0
            }
            #endif
            try AESingFFT.transform(real: &real, imag: &imag, inverse: false)
            let dstBase = frame * bins
            out.real.withUnsafeMutableBufferPointer { dst in
                real.withUnsafeBufferPointer { src in
                    guard let dBase = dst.baseAddress, let sBase = src.baseAddress else { return }
                    (dBase + dstBase).update(from: sBase, count: bins)
                }
            }
            out.imag.withUnsafeMutableBufferPointer { dst in
                imag.withUnsafeBufferPointer { src in
                    guard let dBase = dst.baseAddress, let sBase = src.baseAddress else { return }
                    (dBase + dstBase).update(from: sBase, count: bins)
                }
            }
        }
        return out
    }

    static func istft(_ spectrogram: AESingSpectrogram, fftSize: Int, hopSize: Int, length: Int) throws -> [Float] {
        guard length > 0 else {
            throw AESingEngineError.modelNotConfigured("ISTFT length must be positive.")
        }
        guard AESingFFT.isSupportedSize(fftSize), hopSize > 0 else {
            throw AESingEngineError.modelNotConfigured("Unsupported ISTFT parameters (fftSize: \(fftSize), hopSize: \(hopSize)).")
        }
        let fullBins = fftSize / 2 + 1
        let hasNyquist = spectrogram.bins == fullBins
        guard hasNyquist || spectrogram.bins == fftSize / 2 else {
            throw AESingEngineError.unexpectedModelOutput(
                "ISTFT expected \(fullBins) or \(fftSize / 2) frequency bins, got \(spectrogram.bins)."
            )
        }
        let bins = spectrogram.bins
        let frames = spectrogram.frames
        guard frames > 0 else {
            throw AESingEngineError.unexpectedModelOutput("ISTFT received an empty spectrogram.")
        }
        let paddedLength = (frames - 1) * hopSize + fftSize
        var out = [Float](repeating: 0, count: paddedLength)
        var envelope = [Float](repeating: 0, count: paddedLength)
        let window = hannWindow(size: fftSize)
        var windowSq = [Float](repeating: 0, count: fftSize)
        #if canImport(Accelerate)
        vDSP_vsq(window, 1, &windowSq, 1, vDSP_Length(fftSize))
        #else
        for n in 0..<fftSize { windowSq[n] = window[n] * window[n] }
        #endif
        var real = [Float](repeating: 0, count: fftSize)
        var imag = [Float](repeating: 0, count: fftSize)
        for frame in 0..<frames {
            let srcBase = frame * bins
            real.withUnsafeMutableBufferPointer { dst in
                spectrogram.real.withUnsafeBufferPointer { src in
                    guard let dBase = dst.baseAddress, let sBase = src.baseAddress else { return }
                    dBase.update(from: sBase + srcBase, count: bins)
                }
            }
            imag.withUnsafeMutableBufferPointer { dst in
                spectrogram.imag.withUnsafeBufferPointer { src in
                    guard let dBase = dst.baseAddress, let sBase = src.baseAddress else { return }
                    dBase.update(from: sBase + srcBase, count: bins)
                }
            }
            if hasNyquist {
                imag[fftSize / 2] = 0
            }
            if fftSize > 2 {
                for bin in 1..<(fftSize / 2) {
                    real[fftSize - bin] = real[bin]
                    imag[fftSize - bin] = -imag[bin]
                }
            }
            try AESingFFT.transform(real: &real, imag: &imag, inverse: true)
            let start = frame * hopSize
            #if canImport(Accelerate)
            real.withUnsafeBufferPointer { realBuf in
                window.withUnsafeBufferPointer { winBuf in
                    windowSq.withUnsafeBufferPointer { winSqBuf in
                        out.withUnsafeMutableBufferPointer { outBuf in
                            envelope.withUnsafeMutableBufferPointer { envBuf in
                                guard let rBase = realBuf.baseAddress,
                                      let wBase = winBuf.baseAddress,
                                      let wSqBase = winSqBuf.baseAddress,
                                      let oBase = outBuf.baseAddress?.advanced(by: start),
                                      let eBase = envBuf.baseAddress?.advanced(by: start) else { return }
                                vDSP_vma(rBase, 1, wBase, 1, oBase, 1, oBase, 1, vDSP_Length(fftSize))
                                vDSP_vadd(eBase, 1, wSqBase, 1, eBase, 1, vDSP_Length(fftSize))
                            }
                        }
                    }
                }
            }
            #else
            for n in 0..<fftSize {
                out[start + n] += real[n] * window[n]
                envelope[start + n] += windowSq[n]
            }
            #endif
        }
        let pad = fftSize / 2
        var result = [Float](repeating: 0, count: length)
        for i in 0..<length {
            let index = pad + i
            guard index < paddedLength else { break }
            let env = envelope[index]
            result[i] = env > 1e-8 ? out[index] / env : 0
        }
        return result
    }

    static func add(_ a: [Float], _ b: [Float]) -> [Float] {
        let count = min(a.count, b.count)
        guard count > 0 else { return [] }
        #if canImport(Accelerate)
        var out = [Float](repeating: 0, count: count)
        var low: Float = -1
        var high: Float = 1
        a.withUnsafeBufferPointer { aBuf in
            b.withUnsafeBufferPointer { bBuf in
                out.withUnsafeMutableBufferPointer { oBuf in
                    guard let aBase = aBuf.baseAddress, let bBase = bBuf.baseAddress, let oBase = oBuf.baseAddress else { return }
                    vDSP_vadd(aBase, 1, bBase, 1, oBase, 1, vDSP_Length(count))
                    vDSP_vclip(oBase, 1, &low, &high, oBase, 1, vDSP_Length(count))
                }
            }
        }
        return out
        #else
        return (0..<count).map { min(1, max(-1, a[$0] + b[$0])) }
        #endif
    }

    static func subtract(_ a: [Float], _ b: [Float]) -> [Float] {
        let count = min(a.count, b.count)
        guard count > 0 else { return [] }
        #if canImport(Accelerate)
        var out = [Float](repeating: 0, count: count)
        var low: Float = -1
        var high: Float = 1
        a.withUnsafeBufferPointer { aBuf in
            b.withUnsafeBufferPointer { bBuf in
                out.withUnsafeMutableBufferPointer { oBuf in
                    guard let aBase = aBuf.baseAddress, let bBase = bBuf.baseAddress, let oBase = oBuf.baseAddress else { return }
                    vDSP_vsub(bBase, 1, aBase, 1, oBase, 1, vDSP_Length(count))
                    vDSP_vclip(oBase, 1, &low, &high, oBase, 1, vDSP_Length(count))
                }
            }
        }
        return out
        #else
        return (0..<count).map { min(1, max(-1, a[$0] - b[$0])) }
        #endif
    }
}
