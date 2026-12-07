import AEFoundation
import CAEDSP
import Foundation

// MARK: - Coefficients

/// Swift-visible biquad coefficients mirroring the real-time kernel layout.
public struct AEBiquadCoefficients: Sendable, Hashable {
    public var b0: Double
    public var b1: Double
    public var b2: Double
    public var a1: Double
    public var a2: Double

    public init(b0: Double, b1: Double, b2: Double, a1: Double, a2: Double) {
        self.b0 = b0
        self.b1 = b1
        self.b2 = b2
        self.a1 = a1
        self.a2 = a2
    }

    public init(_ value: ae_biquad_coeffs) {
        b0 = value.b0
        b1 = value.b1
        b2 = value.b2
        a1 = value.a1
        a2 = value.a2
    }

    public var kernelValue: ae_biquad_coeffs {
        ae_biquad_coeffs(b0: b0, b1: b1, b2: b2, a1: a1, a2: a2)
    }

    /// Complex response at `frequency` for a given sample rate.
    public func response(at frequency: Double, sampleRate: Double) -> AEComplexResponse {
        guard frequency >= 0, sampleRate > 0 else { return AEComplexResponse(magnitude: 0, phaseRadians: 0) }
        let omega = 2 * Double.pi * frequency / sampleRate
        let cos1 = cos(omega), cos2 = cos(2 * omega)
        let sin1 = -sin(omega), sin2 = -sin(2 * omega)

        let numeratorReal = b0 + b1 * cos1 + b2 * cos2
        let numeratorImag = b1 * sin1 + b2 * sin2
        let denominatorReal = 1 + a1 * cos1 + a2 * cos2
        let denominatorImag = a1 * sin1 + a2 * sin2

        let numeratorMagnitude = (numeratorReal * numeratorReal + numeratorImag * numeratorImag).squareRoot()
        let denominatorMagnitude = (denominatorReal * denominatorReal + denominatorImag * denominatorImag).squareRoot()
        guard denominatorMagnitude > 0 else { return AEComplexResponse(magnitude: 0, phaseRadians: 0) }

        let magnitude = numeratorMagnitude / denominatorMagnitude
        let phase = atan2(numeratorImag, numeratorReal) - atan2(denominatorImag, denominatorReal)
        return AEComplexResponse(magnitude: magnitude, phaseRadians: phase)
    }

    public func magnitudeDB(at frequency: Double, sampleRate: Double) -> Double {
        let magnitude = response(at: frequency, sampleRate: sampleRate).magnitude
        return 20 * log10(max(magnitude, 1e-12))
    }
}

/// Magnitude and phase of a filter at one frequency.
public struct AEComplexResponse: Sendable, Hashable {
    public var magnitude: Double
    public var phaseRadians: Double

    public init(magnitude: Double, phaseRadians: Double) {
        self.magnitude = magnitude
        self.phaseRadians = phaseRadians
    }

    public var magnitudeDB: Double { 20 * log10(max(magnitude, 1e-12)) }
    public var phaseDegrees: Double { phaseRadians * 180 / .pi }

    /// Unwrapped group delay in samples at `frequency`.
    public func groupDelaySamples(frequency: Double, sampleRate: Double) -> Double {
        guard sampleRate > 0, frequency > 0 else { return 0 }
        let omega = 2 * Double.pi * frequency / sampleRate
        return -phaseRadians / omega
    }
}

/// Combined response of a cascade.
public struct AEEQResponse: Sendable, Hashable {
    public var magnitudeDB: Double
    public var phaseDegrees: Double

    public init(magnitudeDB: Double, phaseDegrees: Double) {
        self.magnitudeDB = magnitudeDB
        self.phaseDegrees = phaseDegrees
    }
}

// MARK: - Designer

/// Designs and evaluates the 32-band parametric/dynamic EQ.
///
/// The designer is pure: it produces coefficient sets for the real-time kernel and real complex
/// responses for the UI. It never mutates playback state.
public struct ParametricEQDesigner: Sendable {
    public var sampleRate: Double
    public var bands: [AEEQBand]

    public init(sampleRate: Double, bands: [AEEQBand]) {
        self.sampleRate = sampleRate
        self.bands = bands
    }

    public static let maximumBands = 32

    public var enabledBands: [AEEQBand] {
        Array(bands.filter(\.isEnabled).prefix(Self.maximumBands))
    }

    /// Samples that can be designed at this rate without violating Nyquist.
    public var designableBands: [AEEQBand] {
        enabledBands.filter { $0.frequency > 1 && $0.frequency < sampleRate * 0.49 }
    }

    private static func kernelType(_ type: AEEQBand.FilterType) -> ae_filter_type {
        switch type {
        case .peaking: AE_FILTER_PEAKING
        case .lowShelf: AE_FILTER_LOW_SHELF
        case .highShelf: AE_FILTER_HIGH_SHELF
        case .lowPass: AE_FILTER_LOW_PASS
        case .highPass: AE_FILTER_HIGH_PASS
        case .notch: AE_FILTER_NOTCH
        case .allPass: AE_FILTER_ALL_PASS
        case .tiltShelf: AE_FILTER_TILT_SHELF
        }
    }

    /// Butterworth order corresponding to a band's slope, or 0 for single-biquad types.
    public static func butterworthOrder(for band: AEEQBand) -> Int {
        switch band.type {
        case .lowPass, .highPass:
            switch band.slopeDBPerOctave {
            case ..<18: return 2
            case ..<36: return 4
            case ..<60: return 6
            default: return 8
            }
        default:
            return 0
        }
    }

    /// One section (or several for low/high-pass slopes) for a band.
    public func sections(for band: AEEQBand) throws(AEError) -> [AEBiquadCoefficients] {
        guard band.frequency > 0, band.frequency < sampleRate * 0.5, sampleRate > 0 else {
            throw .invalid("Band frequency \(band.frequency) Hz is outside (0, \(sampleRate / 2)).")
        }
        let order = Self.butterworthOrder(for: band)
        if order > 0 {
            var raw = [ae_biquad_coeffs](repeating: ae_biquad_coeffs(b0: 1, b1: 0, b2: 0, a1: 0, a2: 0), count: 8)
            let count = raw.withUnsafeMutableBufferPointer { buffer in
                ae_biquad_design_butterworth(
                    band.type == .highPass ? Int32(1) : Int32(0),
                    sampleRate,
                    band.frequency,
                    Int32(order),
                    buffer.baseAddress,
                    Int32(buffer.count)
                )
            }
            guard count > 0 else {
                throw .invalid("The kernel rejected a Butterworth design for \(band.frequency) Hz.")
            }
            return raw.prefix(Int(count)).map(AEBiquadCoefficients.init)
        }

        var output = ae_biquad_coeffs(b0: 1, b1: 0, b2: 0, a1: 0, a2: 0)
        let status = ae_biquad_design(
            Self.kernelType(band.type),
            sampleRate,
            band.frequency,
            band.gainDB,
            band.q,
            band.slopeDBPerOctave,
            &output
        )
        guard status == 0 else {
            throw .invalid("The kernel rejected an EQ design (\(band.type.displayName) at \(band.frequency) Hz).")
        }
        return [AEBiquadCoefficients(output)]
    }

    /// All sections for all enabled bands, in band order.
    public func allSections() throws(AEError) -> [AEBiquadCoefficients] {
        var result: [AEBiquadCoefficients] = []
        for band in designableBands {
            result.append(contentsOf: try sections(for: band))
        }
        return result
    }

    /// Combined magnitude/phase at one frequency.
    public func response(at frequency: Double) -> AEEQResponse {
        guard frequency >= 0, sampleRate > 0 else {
            return AEEQResponse(magnitudeDB: 0, phaseDegrees: 0)
        }
        var totalMagnitude = 1.0
        var totalPhase = 0.0
        for band in designableBands {
            guard let sections = try? sections(for: band) else { continue }
            for section in sections {
                let response = section.response(at: frequency, sampleRate: sampleRate)
                totalMagnitude *= response.magnitude
                totalPhase += response.phaseRadians
            }
        }
        let magnitudeDB = 20 * log10(max(totalMagnitude, 1e-12))
        return AEEQResponse(magnitudeDB: magnitudeDB, phaseDegrees: totalPhase * 180 / .pi)
    }

    public func magnitudeDB(at frequency: Double) -> Double {
        response(at: frequency).magnitudeDB
    }

    /// Headroom needed so the cascade never boosts above 0 dB.
    ///
    /// Evaluated on a 1/48-octave grid from 20 Hz to 20 kHz (clamped below Nyquist), which is
    /// dense enough for every supported filter type. Returns a non-positive preamp value.
    public func preampHeadroomDB() -> Double {
        let maximumFrequency = min(20_000, sampleRate * 0.49)
        guard maximumFrequency > 20 else { return 0 }
        var maximum: Double = 0
        let stepsPerOctave = 48.0
        var frequency = 20.0
        while frequency <= maximumFrequency {
            maximum = max(maximum, magnitudeDB(at: frequency))
            frequency *= pow(2, 1 / stepsPerOctave)
        }
        return maximum > 0 ? -maximum : 0
    }

    /// Bands scaled by the preamp so the response peak lands at 0 dB.
    public func preampCompensatedBands(maximumAttenuation: Double = 36) -> [AEEQBand] {
        let headroom = max(preampHeadroomDB(), -abs(maximumAttenuation))
        return bands.map { band in
            var copy = band
            copy.gainDB += headroom
            return copy
        }
    }

    /// Real impulse response of the cascade, used for verification and the FIR fallback.
    public func impulseResponse(frames: Int = 4_096) -> [Double] {
        guard frames > 0, let sections = try? allSections(), !sections.isEmpty else {
            var impulse = [Double](repeating: 0, count: max(0, frames))
            if !impulse.isEmpty { impulse[0] = 1 }
            return impulse
        }
        var channel = [Double](repeating: 0, count: frames)
        channel[0] = 1
        for section in sections {
            var coefficients = section.kernelValue
            channel.withUnsafeMutableBufferPointer { buffer in
                var z1 = 0.0
                var z2 = 0.0
                ae_biquad_process(&coefficients, &z1, &z2, buffer.baseAddress, buffer.baseAddress, Int32(frames))
            }
        }
        return channel
    }
}
