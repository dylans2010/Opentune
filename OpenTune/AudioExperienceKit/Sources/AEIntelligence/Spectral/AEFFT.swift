import Foundation

// MARK: - FFT

/// Iterative radix-2 complex FFT with precomputed twiddles. Magnitude only, no external deps.
public struct AEComplexFFT: Sendable {
    public let size: Int
    private let cosTable: [Double]
    private let sinTable: [Double]
    private let reversed: [Int]

    public init?(size: Int) {
        guard size >= 4, size & (size - 1) == 0 else { return nil }
        self.size = size
        var cosTable = [Double](repeating: 0, count: size / 2)
        var sinTable = [Double](repeating: 0, count: size / 2)
        for index in 0..<(size / 2) {
            let angle = -2.0 * Double.pi * Double(index) / Double(size)
            cosTable[index] = cos(angle)
            sinTable[index] = sin(angle)
        }
        var reversed = [Int](repeating: 0, count: size)
        var bits = 0
        while (1 << bits) < size { bits += 1 }
        for index in 0..<size {
            var value = index
            var result = 0
            for _ in 0..<bits {
                result = (result << 1) | (value & 1)
                value >>= 1
            }
            reversed[index] = result
        }
        self.cosTable = cosTable
        self.sinTable = sinTable
        self.reversed = reversed
    }

    /// In-place forward transform of a real signal. `imag` must be zero-initialized.
    public func forward(real: inout [Double], imag: inout [Double]) {
        let n = size
        for index in 0..<n {
            let j = reversed[index]
            if j > index {
                real.swapAt(index, j)
                imag.swapAt(index, j)
            }
        }
        var length = 2
        while length <= n {
            let half = length / 2
            let step = n / length
            for start in stride(from: 0, to: n, by: length) {
                var k = 0
                for offset in 0..<half {
                    let even = start + offset
                    let odd = even + half
                    let wr = cosTable[k]
                    let wi = sinTable[k]
                    let tr = real[odd] * wr - imag[odd] * wi
                    let ti = real[odd] * wi + imag[odd] * wr
                    real[odd] = real[even] - tr
                    imag[odd] = imag[even] - ti
                    real[even] += tr
                    imag[even] += ti
                    k += step
                }
            }
            length <<= 1
        }
    }

    public func magnitudes(_ samples: [Double]) -> [Double] {
        var real = [Double](repeating: 0, count: size)
        var imag = [Double](repeating: 0, count: size)
        let count = min(size, samples.count)
        for index in 0..<count { real[index] = samples[index] }
        forward(real: &real, imag: &imag)
        var result = [Double](repeating: 0, count: size / 2 + 1)
        for bin in 0...size / 2 {
            result[bin] = (real[bin] * real[bin] + imag[bin] * imag[bin]).squareRoot()
        }
        return result
    }
}

/// Hann-windowed STFT.
public struct AESTFT: Sendable {
    public let fftSize: Int
    public let hopSize: Int
    public let sampleRate: Double
    private let window: [Double]
    private let fft: AEComplexFFT

    public init?(fftSize: Int = 2048, hopSize: Int = 512, sampleRate: Double) {
        guard let fft = AEComplexFFT(size: fftSize), hopSize > 0, hopSize <= fftSize else { return nil }
        self.fftSize = fftSize
        self.hopSize = hopSize
        self.sampleRate = sampleRate
        self.fft = fft
        var window = [Double](repeating: 0, count: fftSize)
        for index in 0..<fftSize {
            window[index] = 0.5 - 0.5 * cos(2 * Double.pi * Double(index) / Double(fftSize))
        }
        self.window = window
    }

    public var binCount: Int { fftSize / 2 + 1 }
    public var frameRate: Double { sampleRate / Double(hopSize) }

    public func frameCount(forSampleCount count: Int) -> Int {
        guard count > 0 else { return 0 }
        return max(0, (count - fftSize) / hopSize + 1)
    }

    /// Flattened magnitude spectrogram in `[frame * binCount + bin]` order.
    public func spectrogram(_ samples: [Float]) -> AESpectrogram {
        let frames = frameCount(forSampleCount: samples.count)
        guard frames > 0 else {
            return AESpectrogram(values: [], frameCount: 0, binCount: binCount, frameRate: frameRate, sampleRate: sampleRate)
        }
        var values = [Float](repeating: 0, count: frames * binCount)
        var real = [Double](repeating: 0, count: fftSize)
        var imag = [Double](repeating: 0, count: fftSize)
        for frame in 0..<frames {
            let start = frame * hopSize
            for index in 0..<fftSize {
                let sample = start + index < samples.count ? Double(samples[start + index]) : 0
                real[index] = sample * window[index]
                imag[index] = 0
            }
            fft.forward(real: &real, imag: &imag)
            let base = frame * binCount
            for bin in 0...fftSize / 2 {
                values[base + bin] = Float((real[bin] * real[bin] + imag[bin] * imag[bin]).squareRoot())
            }
        }
        return AESpectrogram(values: values, frameCount: frames, binCount: binCount, frameRate: frameRate, sampleRate: sampleRate)
    }

    public func frequency(forBin bin: Int) -> Double {
        Double(bin) * sampleRate / Double(fftSize)
    }
}

public struct AESpectrogram: Sendable {
    public let values: [Float]
    public let frameCount: Int
    public let binCount: Int
    public let frameRate: Double
    public let sampleRate: Double

    public init(values: [Float], frameCount: Int, binCount: Int, frameRate: Double, sampleRate: Double) {
        self.values = values
        self.frameCount = frameCount
        self.binCount = binCount
        self.frameRate = frameRate
        self.sampleRate = sampleRate
    }

    @inline(__always)
    public func magnitude(frame: Int, bin: Int) -> Float {
        guard frame >= 0, frame < frameCount, bin >= 0, bin < binCount else { return 0 }
        return values[frame * binCount + bin]
    }

    public func row(_ frame: Int) -> ArraySlice<Float> {
        guard frame >= 0, frame < frameCount else { return [][...] }
        let start = frame * binCount
        return values[start..<(start + binCount)]
    }

    public func bandEnergy(frame: Int, lowBin: Int, highBin: Int) -> Double {
        guard frame >= 0, frame < frameCount else { return 0 }
        let low = max(1, lowBin)
        let high = min(binCount - 1, highBin)
        guard high >= low else { return 0 }
        var sum = 0.0
        for bin in low...high {
            let value = Double(magnitude(frame: frame, bin: bin))
            sum += value * value
        }
        return sum
    }

    public func bin(forFrequency frequency: Double) -> Int {
        Int((frequency / sampleRate * Double(binCount * 2 - 2)).rounded())
    }
}

// MARK: - Log-frequency / CQT-style transform

/// A high-resolution log-frequency spectrum derived from a zero-padded STFT.
///
/// This is a spectral re-sampling of an FFT, not a time-domain constant-Q kernel bank; the class
/// name and documentation say so. It is deterministic and accurate enough for chroma, tuning and
/// harmonic analysis at the resolution used here.
public struct AELogFrequencyTransform: Sendable {
    public let minimumFrequency: Double
    public let maximumFrequency: Double
    public let binsPerOctave: Int
    public let centerFrequencies: [Double]

    public init(minimumFrequency: Double = 55, maximumFrequency: Double = 5_000, binsPerOctave: Int = 36) {
        self.minimumFrequency = minimumFrequency
        self.maximumFrequency = maximumFrequency
        self.binsPerOctave = binsPerOctave
        let count = max(1, Int((log2(maximumFrequency / minimumFrequency) * Double(binsPerOctave)).rounded()))
        self.centerFrequencies = (0..<count).map { index in
            minimumFrequency * pow(2, Double(index) / Double(binsPerOctave))
        }
    }

    /// Interpolates a magnitude spectrum at the log-frequency centers.
    public func project(magnitudes: [Double], sampleRate: Double, fftSize: Int) -> [Double] {
        guard !magnitudes.isEmpty, fftSize > 0 else { return [] }
        let binWidth = sampleRate / Double(fftSize)
        return centerFrequencies.map { frequency in
            let position = frequency / binWidth
            let lower = Int(position)
            guard lower >= 0, lower + 1 < magnitudes.count else { return 0 }
            let fraction = position - Double(lower)
            return magnitudes[lower] * (1 - fraction) + magnitudes[lower + 1] * fraction
        }
    }
}
