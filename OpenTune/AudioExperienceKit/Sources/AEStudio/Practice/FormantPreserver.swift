import Foundation

/// Restores the source spectral envelope after a WSOLA pitch shift.
///
/// WSOLA moves every partial by the transposition ratio, so formants move with the pitch. This stage
/// estimates the smooth spectral envelope of the source and of the shifted result per overlap frame
/// (real cepstrum, low-quefrency liftering), then applies the source-to-result envelope ratio as a
/// zero-phase gain. Harmonics keep their new pitch while the resonances return to their original
/// frequencies. Unity transposition is never processed.
enum FormantPreserver {
    private static let frameSize = 2_048
    private static let hop = 512
    private static let lifterLength = 48
    private static let minimumGain = 0.25
    private static let maximumGain = 4.0

    static func preserve(input: [Float], output: [Float], semitones: Double) -> [Float] {
        guard abs(semitones) > 0.01, input.count > frameSize, output.count > frameSize else {
            return output
        }
        if let global = globalPreserve(input: input, output: output) { return global }
        let count = min(input.count, output.count)
        var result = [Double](repeating: 0, count: count)
        var weight = [Double](repeating: 0, count: count)
        let window = hann(count: frameSize)
        var position = 0
        while position + frameSize <= count {
            // The kernel's output is not guaranteed to have the input's exact length; align by
            // relative time so the envelope comparison follows the same part of the sound.
            let sourceStart = min(
                max(0, input.count - frameSize),
                Int(Double(position) / Double(count) * Double(input.count))
            )
            let source = input[sourceStart..<(sourceStart + frameSize)].map(Double.init)
            let shifted = output[position..<(position + frameSize)].map(Double.init)
            if let corrected = correct(source: source, shifted: shifted, window: window) {
                for index in 0..<frameSize {
                    result[position + index] += corrected[index] * window[index]
                    weight[position + index] += window[index] * window[index]
                }
            } else {
                for index in 0..<frameSize {
                    result[position + index] += shifted[index] * window[index] * window[index]
                    weight[position + index] += window[index] * window[index]
                }
            }
            position += hop
        }
        // Tail frames are copied unchanged; there is no earlier frame to borrow an envelope from.
        if position < count {
            for index in position..<count {
                result[index] += Double(output[index]) * 1e-9
                weight[index] += 1e-9
            }
        }
        var outputPlane = [Float](repeating: 0, count: count)
        for index in 0..<count {
            let value = weight[index] > 1e-12 ? result[index] / weight[index] : Double(output[index])
            outputPlane[index] = Float(value.isFinite ? value : 0)
        }
        return outputPlane
    }

    /// Whole-signal envelope correction. It needs no time alignment and is used whenever the file
    /// fits in one FFT; the frame path below remains for long programme material.
    private static func globalPreserve(input: [Float], output: [Float]) -> [Float]? {
        var size = 1
        let needed = max(input.count, output.count)
        while size < needed { size <<= 1 }
        guard size <= 262_144 else { return nil }
        var source = [Double](repeating: 0, count: size)
        var shifted = [Double](repeating: 0, count: size)
        for index in 0..<input.count { source[index] = Double(input[index]) }
        for index in 0..<output.count { shifted[index] = Double(output[index]) }
        guard let sourceSpectrum = fft(source), let shiftedSpectrum = fft(shifted) else { return nil }
        let sourceEnvelope = envelope(sourceSpectrum)
        let shiftedEnvelope = envelope(shiftedSpectrum)
        var corrected = shiftedSpectrum
        for index in 0..<corrected.count {
            let ratio = sourceEnvelope[index] / max(shiftedEnvelope[index], 1e-12)
            let gain = min(max(ratio, minimumGain), maximumGain)
            corrected[index].re *= gain
            corrected[index].im *= gain
        }
        let time = ifft(corrected)
        return output.indices.map { index in
            let value = time[index].re
            return Float(value.isFinite ? value : 0)
        }
    }

    private static func correct(source: [Double], shifted: [Double], window: [Double]) -> [Double]? {
        guard source.count == window.count, shifted.count == window.count else { return nil }
        guard let sourceSpectrum = fft(zip(source, window).map { $0 * $1 }),
              let shiftedSpectrum = fft(zip(shifted, window).map { $0 * $1 })
        else { return nil }
        let sourceEnvelope = envelope(sourceSpectrum)
        let shiftedEnvelope = envelope(shiftedSpectrum)
        guard sourceEnvelope.count == shiftedEnvelope.count else { return nil }
        var corrected = shiftedSpectrum
        for index in 0..<corrected.count {
            let ratio = sourceEnvelope[index] / max(shiftedEnvelope[index], 1e-12)
            corrected[index].re *= min(max(ratio, minimumGain), maximumGain)
            corrected[index].im *= min(max(ratio, minimumGain), maximumGain)
        }
        let time = ifft(corrected)
        return time.prefix(frameSize).map(\.re)
    }

    /// Smooth log-magnitude envelope of a block, for verification and diagnostics.
    static func spectralEnvelope(of samples: [Float]) -> [Double]? {
        let window = hann(count: samples.count)
        guard let spectrum = fft(zip(samples, window).map { Double($0) * $1 }) else { return nil }
        return envelope(spectrum)
    }

    /// Smooth log-magnitude envelope from the real cepstrum.
    private static func envelope(_ spectrum: [Complex]) -> [Double] {
        let count = spectrum.count
        var logMagnitude = [Complex](repeating: Complex(0, 0), count: count)
        for index in 0..<count {
            let magnitude = max((spectrum[index].re * spectrum[index].re + spectrum[index].im * spectrum[index].im).squareRoot(), 1e-12)
            logMagnitude[index] = Complex(log(magnitude), 0)
        }
        var cepstrum = ifft(logMagnitude)
        for index in lifterLength..<(count - lifterLength) {
            cepstrum[index] = Complex(0, 0)
        }
        let smoothed = fft(cepstrum.map(\.re))
        guard let smoothed else { return [Double](repeating: 1, count: count) }
        return smoothed.map { exp($0.re) }
    }

    // MARK: FFT

    struct Complex {
        var re: Double
        var im: Double
        init(_ re: Double, _ im: Double) {
            self.re = re
            self.im = im
        }
    }

    private static func hann(count: Int) -> [Double] {
        (0..<count).map { 0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(count - 1)) }
    }

    static func fft(_ real: [Double]) -> [Complex]? {
        guard real.count >= 2, real.count & (real.count - 1) == 0 else { return nil }
        return transform(real.map { Complex($0, 0) }, inverse: false)
    }

    private static func ifft(_ values: [Complex]) -> [Complex] {
        let transformed = transform(values, inverse: true)
        let scale = 1 / Double(values.count)
        return transformed.map { Complex($0.re * scale, $0.im * scale) }
    }

    private static func transform(_ input: [Complex], inverse: Bool) -> [Complex] {
        let count = input.count
        var values = input
        // Bit-reversal permutation.
        var j = 0
        for i in 1..<count {
            var bit = count >> 1
            while j & bit != 0 {
                j ^= bit
                bit >>= 1
            }
            j ^= bit
            if i < j { values.swapAt(i, j) }
        }
        var length = 2
        while length <= count {
            let angle = (inverse ? 2 : -2) * Double.pi / Double(length)
            let step = Complex(cos(angle), sin(angle))
            for start in stride(from: 0, to: count, by: length) {
                var w = Complex(1, 0)
                for offset in 0..<(length / 2) {
                    let even = values[start + offset]
                    let odd = values[start + offset + length / 2]
                    let product = Complex(
                        odd.re * w.re - odd.im * w.im,
                        odd.re * w.im + odd.im * w.re
                    )
                    values[start + offset] = Complex(even.re + product.re, even.im + product.im)
                    values[start + offset + length / 2] = Complex(even.re - product.re, even.im - product.im)
                    w = Complex(w.re * step.re - w.im * step.im, w.re * step.im + w.im * step.re)
                }
            }
            length <<= 1
        }
        return values
    }
}
