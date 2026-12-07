import Foundation

/// Triangular mel filterbank over an FFT magnitude spectrum, plus MFCCs.
public struct AEMelFilterbank: Sendable {
    public let filterCount: Int
    private let starts: [Int]
    private let centers: [Int]
    private let ends: [Int]

    public init(sampleRate: Double, fftSize: Int, filterCount: Int = 26, minimumFrequency: Double = 40, maximumFrequency: Double = 8_000) {
        let count = max(1, filterCount)
        self.filterCount = count
        let binCount = fftSize / 2 + 1
        let binWidth = sampleRate / Double(fftSize)
        let lowMel = Self.mel(minimumFrequency)
        let highMel = Self.mel(min(maximumFrequency, sampleRate / 2))
        var starts = [Int](repeating: 0, count: count)
        var centers = [Int](repeating: 0, count: count)
        var ends = [Int](repeating: 0, count: count)
        for index in 0..<count {
            let low = lowMel + (highMel - lowMel) * Double(index) / Double(count + 1)
            let center = lowMel + (highMel - lowMel) * Double(index + 1) / Double(count + 1)
            let high = lowMel + (highMel - lowMel) * Double(index + 2) / Double(count + 1)
            starts[index] = min(binCount - 1, max(0, Int((Self.inverseMel(low) / binWidth).rounded())))
            centers[index] = min(binCount - 1, max(0, Int((Self.inverseMel(center) / binWidth).rounded())))
            ends[index] = min(binCount - 1, max(0, Int((Self.inverseMel(high) / binWidth).rounded())))
        }
        self.starts = starts
        self.centers = centers
        self.ends = ends
    }

    public static func mel(_ frequency: Double) -> Double {
        2_595 * log10(1 + max(0, frequency) / 700)
    }

    public static func inverseMel(_ mel: Double) -> Double {
        700 * (pow(10, mel / 2_595) - 1)
    }

    public func energies(spectrogram: AESpectrogram, frame: Int) -> [Double] {
        var result = [Double](repeating: 0, count: filterCount)
        for index in 0..<filterCount {
            let start = starts[index]
            let center = centers[index]
            let end = ends[index]
            guard center > start, end > center else { continue }
            var sum = 0.0
            for bin in start..<center {
                let value = Double(spectrogram.magnitude(frame: frame, bin: bin))
                sum += value * value * Double(bin - start) / Double(center - start)
            }
            for bin in center..<end {
                let value = Double(spectrogram.magnitude(frame: frame, bin: bin))
                sum += value * value * Double(end - bin) / Double(end - center)
            }
            result[index] = max(1e-12, sum)
        }
        return result
    }

    /// DCT-II based cepstral coefficients, keeping `count` coefficients.
    public static func mfcc(from melEnergies: [Double], count: Int = 13) -> [Double] {
        let n = melEnergies.count
        guard n > 0 else { return [] }
        let logEnergies = melEnergies.map { log($0) }
        return (0..<count).map { coefficient in
            var sum = 0.0
            for index in 0..<n {
                sum += logEnergies[index] * cos(Double.pi * Double(coefficient) * (Double(index) + 0.5) / Double(n))
            }
            return sum / Double(n)
        }
    }
}
