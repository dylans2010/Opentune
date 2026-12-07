import Foundation
import AEFoundation
import CAEDSP

// MARK: - Filter bank

/// A decoded binaural filter bank: one FIR per ambisonic channel and ear.
///
/// Layout is `[ear][channel][tap]`, ear 0 = left, ear 1 = right.
public struct AEBinauralFilterBank: Sendable {
    public var order: Int
    public var sampleRate: Double
    public var taps: Int
    public var filters: [Float]
    public var provenance: AEHRTFProvenance
    /// True when the bank was designed with magnitude least squares above 1.5 kHz.
    public var isMagLS: Bool

    public init(
        order: Int,
        sampleRate: Double,
        taps: Int,
        filters: [Float],
        provenance: AEHRTFProvenance,
        isMagLS: Bool
    ) {
        self.order = order
        self.sampleRate = sampleRate
        self.taps = taps
        self.filters = filters
        self.provenance = provenance
        self.isMagLS = isMagLS
    }

    public var channelCount: Int { (order + 1) * (order + 1) }

    public func filter(ear: Int, channel: Int) -> ArraySlice<Float> {
        guard ear == 0 || ear == 1, channel >= 0, channel < channelCount else { return [] }
        let base = (ear * channelCount + channel) * taps
        return filters[base..<(base + taps)]
    }

    /// Complete transfer magnitude for a plane wave from `direction`, per ear.
    public func response(azimuthDegrees: Double, elevationDegrees: Double, fftSize: Int = 512) throws -> [[Double]] {
        let channels = channelCount
        var sh = [Double](repeating: 0, count: channels)
        ae_hoa_eval_sh(Int32(order), azimuthDegrees, elevationDegrees, &sh)
        let fft = try AEComplexFFT(size: fftSize)
        var spectra: [[Double]] = []
        for ear in 0..<2 {
            var real = [Double](repeating: 0, count: fftSize)
            var imaginary = [Double](repeating: 0, count: fftSize)
            for channel in 0..<channels {
                let base = (ear * channels + channel) * taps
                for tap in 0..<taps { real[tap] += Double(filters[base + tap]) * sh[channel] }
            }
            fft.transform(real: &real, imaginary: &imaginary)
            spectra.append((0...(fftSize / 2)).map { bin in
                (real[bin] * real[bin] + imaginary[bin] * imaginary[bin]).squareRoot()
            })
        }
        return spectra
    }
}

// MARK: - Compiler

/// Designs MagLS binaural decoding filters from an HRIR set.
///
/// Below 1.5 kHz the design is a regularized complex least-squares fit, preserving interaural time
/// differences. Above 1.5 kHz it iterates magnitude-least-squares (MagLS), which trades phase
/// accuracy for a smooth, comb-free magnitude response — the property that keeps ambisonic binaural
/// rendering from sounding hollow.
public struct AEBinauralBankCompiler: Sendable {
    public var regularization: Double
    public var magnitudeIterations: Int
    public var magnitudeCrossoverHz: Double

    public init(
        regularization: Double = 1e-5,
        magnitudeIterations: Int = 4,
        magnitudeCrossoverHz: Double = 1_500
    ) {
        self.regularization = max(regularization, 0)
        self.magnitudeIterations = max(1, magnitudeIterations)
        self.magnitudeCrossoverHz = magnitudeCrossoverHz
    }

    public func compile(
        hrtf: AEHRIRSet,
        order: Int,
        filterTaps: Int = 256,
        sampleRate: Double? = nil
    ) throws(AEError) -> AEBinauralFilterBank {
        guard (1...3).contains(order) else {
            throw AEError(code: .invalidArgument, message: "Binaural bank supports HOA orders 1…3.")
        }
        let rate = sampleRate ?? hrtf.sampleRate
        guard filterTaps >= 32, filterTaps & (filterTaps - 1) == 0, filterTaps <= 2_048 else {
            throw AEError(code: .invalidArgument, message: "Filter taps must be a power of two in 32…2048.")
        }
        let channels = (order + 1) * (order + 1)
        let directions = hrtf.directions
        guard directions.count >= channels else {
            throw AEError(code: .invalidArgument, message: "At least \(channels) HRIR directions are required.")
        }

        let fft = try AEComplexFFT(size: filterTaps)
        let directionCount = directions.count
        let binCount = filterTaps / 2 + 1

        // SH matrix.
        var sh = [[Double]](repeating: [Double](repeating: 0, count: channels), count: directionCount)
        for (index, direction) in directions.enumerated() {
            ae_hoa_eval_sh(Int32(order), direction.azimuthDegrees, direction.elevationDegrees, &sh[index])
        }

        // HRTF spectra: [ear][direction][bin] as (re, im).
        var targets = [[[[Double]]]]()
        for ear in 0..<2 {
            var perDirection = [[[Double]]]()
            perDirection.reserveCapacity(directionCount)
            for directionIndex in 0..<directionCount {
                var real = [Double](repeating: 0, count: filterTaps)
                var imaginary = [Double](repeating: 0, count: filterTaps)
                for tap in 0..<min(filterTaps, hrtf.taps) {
                    real[tap] = Double(hrtf.impulseResponses[(directionIndex * 2 + ear) * hrtf.taps + tap])
                }
                fft.transform(real: &real, imaginary: &imaginary)
                var spectrum = [[Double]](repeating: [0, 0], count: binCount)
                for bin in 0..<binCount { spectrum[bin] = [real[bin], imaginary[bin]] }
                perDirection.append(spectrum)
            }
            targets.append(perDirection)
        }

        // Smooth the target magnitude above the MagLS crossover so the iterative fit cannot chase a
        // single-bin notch. Phase fidelity below the crossover is untouched.
        let crossoverBin = max(1, Int(magnitudeCrossoverHz / rate * Double(filterTaps)))
        var smoothedMagnitudes = [[[Double]]](repeating: [], count: 2)
        for ear in 0..<2 {
            smoothedMagnitudes[ear] = (0..<directionCount).map { directionIndex in
                var magnitudes = [Double](repeating: 0, count: binCount)
                for bin in 0..<binCount {
                    let target = targets[ear][directionIndex][bin]
                    let magnitude = (target[0] * target[0] + target[1] * target[1]).squareRoot()
                    guard bin >= crossoverBin else {
                        magnitudes[bin] = magnitude
                        continue
                    }
                    var sum = 0.0
                    var count = 0
                    for offset in -2...2 {
                        let neighbour = bin + offset
                        guard neighbour >= 0, neighbour < binCount else { continue }
                        let value = targets[ear][directionIndex][neighbour]
                        sum += (value[0] * value[0] + value[1] * value[1]).squareRoot()
                        count += 1
                    }
                    magnitudes[bin] = count > 0 ? sum / Double(count) : magnitude
                }
                return magnitudes
            }
        }

        // Solution spectra: [ear][channel][bin] as (re, im).
        var spectra = [[[[Double]]]](
            repeating: [[[Double]]](repeating: [[Double]](repeating: [0, 0], count: binCount), count: channels),
            count: 2
        )

        for ear in 0..<2 {
            for bin in 0..<binCount {
                let frequency = Double(bin) * rate / Double(filterTaps)
                let targetsForBin = targets[ear].map { $0[bin] }
                var solution = try solve(sh: sh, targets: targetsForBin, channels: channels)
                if frequency > magnitudeCrossoverHz, magnitudeIterations > 0 {
                    for _ in 0..<magnitudeIterations {
                        var rotated = [[Double]](repeating: [0, 0], count: directionCount)
                        for directionIndex in 0..<directionCount {
                            var re = 0.0
                            var im = 0.0
                            for channel in 0..<channels {
                                re += sh[directionIndex][channel] * solution[channel][0]
                                im += sh[directionIndex][channel] * solution[channel][1]
                            }
                            let achieved = (re * re + im * im).squareRoot()
                            let target = targetsForBin[directionIndex]
                            let desired = smoothedMagnitudes[ear][directionIndex][bin]
                            if achieved > 1e-12 {
                                let scale = desired / achieved
                                rotated[directionIndex] = [re * scale, im * scale]
                            } else {
                                rotated[directionIndex] = target
                            }
                        }
                        solution = try solve(sh: sh, targets: rotated, channels: channels)
                    }
                }
                for channel in 0..<channels { spectra[ear][channel][bin] = solution[channel] }
            }
        }

        // Inverse transform each filter.
        var filters = [Float](repeating: 0, count: 2 * channels * filterTaps)
        for ear in 0..<2 {
            for channel in 0..<channels {
                var real = [Double](repeating: 0, count: filterTaps)
                var imaginary = [Double](repeating: 0, count: filterTaps)
                for bin in 0..<binCount {
                    real[bin] = spectra[ear][channel][bin][0]
                    imaginary[bin] = spectra[ear][channel][bin][1]
                }
                for bin in 1..<(filterTaps / 2) {
                    real[filterTaps - bin] = spectra[ear][channel][bin][0]
                    imaginary[filterTaps - bin] = -spectra[ear][channel][bin][1]
                }
                fft.transform(real: &real, imaginary: &imaginary, inverse: true)
                let base = (ear * channels + channel) * filterTaps
                let fadeStart = Int(Double(filterTaps) * 0.75)
                for tap in 0..<filterTaps {
                    var value = real[tap]
                    if tap >= fadeStart {
                        let t = Double(tap - fadeStart) / Double(filterTaps - fadeStart)
                        value *= 0.5 + 0.5 * cos(Double.pi * t)
                    }
                    filters[base + tap] = Float(value)
                }
            }
        }

        return AEBinauralFilterBank(
            order: order,
            sampleRate: rate,
            taps: filterTaps,
            filters: filters,
            provenance: hrtf.provenance,
            isMagLS: true
        )
    }

    // MARK: Regularized least squares

    /// Solves `(YᵀY + λI) h = Yᵀ t` for every channel, with complex arithmetic.
    private func solve(sh: [[Double]], targets: [[Double]], channels: Int) throws(AEError) -> [[Double]] {
        let directionCount = sh.count
        var gram = [[Double]](repeating: [Double](repeating: 0, count: channels * 2), count: channels)
        for i in 0..<channels {
            for j in 0..<channels {
                var sum = 0.0
                for d in 0..<directionCount { sum += sh[d][i] * sh[d][j] }
                gram[i][j * 2] = sum
            }
            gram[i][i * 2] += regularization
        }

        var rhs = [Double](repeating: 0, count: channels * 2)
        for i in 0..<channels {
            var re = 0.0
            var im = 0.0
            for d in 0..<directionCount {
                re += sh[d][i] * targets[d][0]
                im += sh[d][i] * targets[d][1]
            }
            rhs[i * 2] = re
            rhs[i * 2 + 1] = im
        }

        let solution = try ComplexGauss.solve(
            matrix: gram,
            rhs: rhs,
            size: channels,
            epsilon: max(regularization, 1e-12)
        )
        var result = [[Double]](repeating: [0, 0], count: channels)
        for index in 0..<channels {
            result[index] = [solution[index * 2], solution[index * 2 + 1]]
        }
        return result
    }
}

// MARK: - Small complex linear solver

enum ComplexGauss {
    /// Solves a dense complex system. `matrix` is `size` rows of `2·size` interleaved (re, im)
    /// coefficients; `rhs` is interleaved too. Returns interleaved (re, im) solution.
    static func solve(matrix: [[Double]], rhs: [Double], size: Int, epsilon: Double) throws(AEError) -> [Double] {
        var a = matrix
        var b = rhs
        let width = size * 2

        for pivot in 0..<size {
            var bestRow = pivot
            var bestMagnitude = 0.0
            for row in pivot..<size {
                let re = a[row][pivot * 2]
                let im = a[row][pivot * 2 + 1]
                let magnitude = re * re + im * im
                if magnitude > bestMagnitude {
                    bestMagnitude = magnitude
                    bestRow = row
                }
            }
            guard bestMagnitude > epsilon else {
                throw AEError(code: .invalidArgument, message: "Binaural design matrix is singular.")
            }
            if bestRow != pivot {
                a.swapAt(pivot, bestRow)
                b.swapAt(pivot * 2, bestRow * 2)
                b.swapAt(pivot * 2 + 1, bestRow * 2 + 1)
            }

            let pr = a[pivot][pivot * 2]
            let pi = a[pivot][pivot * 2 + 1]
            let denominator = pr * pr + pi * pi
            for column in stride(from: 0, to: width, by: 2) {
                let re = a[pivot][column]
                let im = a[pivot][column + 1]
                a[pivot][column] = (re * pr + im * pi) / denominator
                a[pivot][column + 1] = (im * pr - re * pi) / denominator
            }
            let br = b[pivot * 2]
            let bi = b[pivot * 2 + 1]
            b[pivot * 2] = (br * pr + bi * pi) / denominator
            b[pivot * 2 + 1] = (bi * pr - br * pi) / denominator

            for row in 0..<size where row != pivot {
                let rr = a[row][pivot * 2]
                let ri = a[row][pivot * 2 + 1]
                if abs(rr) < 1e-18 && abs(ri) < 1e-18 { continue }
                for column in stride(from: 0, to: width, by: 2) {
                    let xr = a[pivot][column]
                    let xi = a[pivot][column + 1]
                    a[row][column] -= rr * xr - ri * xi
                    a[row][column + 1] -= rr * xi + ri * xr
                }
                let xr = b[pivot * 2]
                let xi = b[pivot * 2 + 1]
                b[row * 2] -= rr * xr - ri * xi
                b[row * 2 + 1] -= rr * xi + ri * xr
            }
        }
        return b
    }
}
