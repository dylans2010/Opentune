import Foundation
import AEFoundation
import CAEDSP

// MARK: - Procedural HRTF

/// A physically motivated synthetic HRTF provider.
///
/// The model combines a Woodworth spherical-head interaural time difference, a frequency-dependent
/// head-shadow low-pass on the contralateral ear, a distance-gain term and an elevation-dependent
/// pinna notch. Its provenance is explicitly `syntheticSphericalHead`: it is not a measurement and
/// must never be presented as a personalised or measured HRTF.
public struct AEProceduralHRTFProvider: Sendable {
    public static let headRadiusMeters = 0.0875
    public static let speedOfSound = 343.0

    public var sampleRate: Double
    public var taps: Int
    public var headRadiusMeters: Double

    public init(sampleRate: Double = 48_000, taps: Int = 256, headRadiusMeters: Double = Self.headRadiusMeters) {
        self.sampleRate = sampleRate
        self.taps = max(32, min(2_048, taps))
        self.headRadiusMeters = headRadiusMeters
    }

    /// Interaural time difference for an azimuth, in seconds (Woodworth's formula).
    public static func woodworthITD(azimuthDegrees: Double, headRadiusMeters: Double = headRadiusMeters) -> Double {
        let azimuthRadians = min(abs(azimuthDegrees), 90) * .pi / 180
        let extraPath = headRadiusMeters * (azimuthRadians + sin(azimuthRadians))
        return extraPath / speedOfSound
    }

    /// A full sphere sampling: rings at elevation 0, ±30, ±60 and ±90 with even azimuth spacing.
    public static func defaultDirections(azimuthStep: Double = 15) -> [AESphericalPosition] {
        var directions: [AESphericalPosition] = []
        let elevations: [(Double, Int)] = [(0, 1), (30, 1), (-30, 1), (60, 1), (-60, 1), (90, 1), (-90, 1)]
        for (elevation, _) in elevations {
            if abs(elevation) == 90 {
                directions.append(AESphericalPosition(azimuthDegrees: 0, elevationDegrees: elevation, distanceMeters: 1))
                continue
            }
            let step = max(5, azimuthStep)
            var azimuth = -180.0
            while azimuth < 180 {
                directions.append(AESphericalPosition(azimuthDegrees: azimuth, elevationDegrees: elevation, distanceMeters: 1))
                azimuth += step
            }
        }
        return directions
    }

    public func makeHRIRSet(directions: [AESphericalPosition]? = nil) throws(AEError) -> AEHRIRSet {
        let directions = directions ?? Self.defaultDirections()
        guard !directions.isEmpty else {
            throw AEError(code: .invalidArgument, message: "At least one HRIR direction is required.")
        }
        let tapCount = taps
        let fft = try AEComplexFFT(size: tapCount)
        var ir = [Float](repeating: 0, count: directions.count * 2 * tapCount)

        for (index, direction) in directions.enumerated() {
            let azimuth = AECoordinates.wrapDegrees(direction.azimuthDegrees)
            let elevation = direction.elevationDegrees
            let itd = Self.woodworthITD(azimuthDegrees: azimuth, headRadiusMeters: headRadiusMeters)
            let ipsilateral: Int = azimuth >= 0 ? 1 : 0
            for ear in 0..<2 {
                let isIpsilateral = ear == ipsilateral
                let delaySeconds = isIpsilateral ? 0 : itd
                let azimuthFactor = min(abs(azimuth), 180) / 180
                let shadowCutoff = isIpsilateral
                    ? 20_000.0
                    : mix(18_000, 1_400 + (1 - azimuthFactor) * 600, t: smoothstep(azimuthFactor))
                let shadowDB = isIpsilateral ? 1.5 * azimuthFactor : -9.0 * smoothstep(azimuthFactor)
                let pinnaNotch = 8_600.0 - elevation * 22.0
                let pinnaDepth = 0.35 + 0.25 * max(0, sin(elevation * .pi / 180))

                var magnitude = [Double](repeating: 0, count: tapCount / 2 + 1)
                var phase = [Double](repeating: 0, count: tapCount / 2 + 1)
                for bin in 0...(tapCount / 2) {
                    let frequency = Double(bin) * sampleRate / Double(tapCount)
                    let shadow = headShadowGain(frequency: frequency, cutoff: shadowCutoff)
                    let gain = shadow * pow(10, shadowDB / 20)
                    let notchWidth = 900.0 + 500.0 * (1 - pinnaDepth)
                    let notch = 1 - pinnaDepth * exp(-pow((frequency - pinnaNotch) / notchWidth, 2))
                    magnitude[bin] = max(1e-6, gain * notch)
                    phase[bin] = -2 * Double.pi * frequency * delaySeconds
                }
                // Build the complex response (magnitude · e^(j phase)), then IFFT to an impulse.
                var real = [Double](repeating: 0, count: tapCount / 2 + 1)
                var imaginary = [Double](repeating: 0, count: tapCount / 2 + 1)
                for bin in 0...(tapCount / 2) {
                    real[bin] = magnitude[bin] * cos(phase[bin])
                    imaginary[bin] = magnitude[bin] * sin(phase[bin])
                }
                var impulse = fft.impulseResponse(real: real, imaginary: imaginary)
                // Taper the tail so the IR has no rectangular truncation ripple.
                for tap in 0..<tapCount {
                    let window: Double
                    let taperStart = Int(Double(tapCount) * 0.6)
                    if tap >= taperStart {
                        let t = Double(tap - taperStart) / Double(tapCount - taperStart)
                        window = 0.5 + 0.5 * cos(Double.pi * t)
                    } else {
                        window = 1
                    }
                    impulse[tap] *= window
                }
                let base = (index * 2 + ear) * tapCount
                for tap in 0..<tapCount {
                    ir[base + tap] = Float(impulse[tap])
                }
            }
        }

        return try AEHRIRSet(
            provenance: .syntheticSphericalHead,
            sampleRate: sampleRate,
            directions: directions,
            taps: tapCount,
            impulseResponses: ir
        )
    }

    private func mix(_ a: Double, _ b: Double, t: Double) -> Double { a + (b - a) * t }
    private func smoothstep(_ t: Double) -> Double {
        let clamped = min(max(t, 0), 1)
        return clamped * clamped * (3 - 2 * clamped)
    }

    /// First-order head-shadow magnitude response with a smooth cutoff transition.
    private func headShadowGain(frequency: Double, cutoff: Double) -> Double {
        let ratio = frequency / max(cutoff, 100)
        return 1 / (1 + ratio * ratio).squareRoot()
    }
}

// MARK: - Anthropometric ITD scaling

/// Scales measured HRIR interaural differences to a listener's head size.
///
/// This changes only the interaural delay and a mild level tilt; it never claims to personalise the
/// spectral cues of a measured dataset.
public struct AEITDAnthropometricScaler: Sendable {
    public var headRadiusMeters: Double

    public init(headRadiusMeters: Double = AEProceduralHRTFProvider.headRadiusMeters) {
        self.headRadiusMeters = headRadiusMeters
    }

    public func scaled(_ set: AEHRIRSet, referenceRadiusMeters: Double = AEProceduralHRTFProvider.headRadiusMeters) throws(AEError) -> AEHRIRSet {
        guard headRadiusMeters > 0.03, headRadiusMeters < 0.2, referenceRadiusMeters > 0 else {
            throw AEError(code: .invalidArgument, message: "Head radius must be within 3…20 cm.")
        }
        let ratio = headRadiusMeters / referenceRadiusMeters
        guard abs(ratio - 1) > 0.001 else { return set }

        let fft = try AEComplexFFT(size: set.taps)
        var output = set.impulseResponses
        for directionIndex in 0..<set.directionCount {
            let direction = set.directions[directionIndex]
            let azimuth = direction.azimuthDegrees
            let earITD = AEProceduralHRTFProvider.woodworthITD(azimuthDegrees: azimuth, headRadiusMeters: referenceRadiusMeters)
            let scaledITD = earITD * ratio
            let deltaSeconds = scaledITD - earITD
            guard abs(deltaSeconds) > 1e-9 else { continue }
            let ipsilateral = azimuth >= 0 ? 1 : 0
            let delaySamples = deltaSeconds * set.sampleRate
            for ear in 0..<2 where ear != ipsilateral {
                let base = (directionIndex * 2 + ear) * set.taps
                var real = [Double](repeating: 0, count: set.taps)
                var imaginary = [Double](repeating: 0, count: set.taps)
                for tap in 0..<set.taps {
                    real[tap] = Double(set.impulseResponses[base + tap])
                }
                fft.transform(real: &real, imaginary: &imaginary)
                for bin in 0..<set.taps {
                    let omega = 2 * Double.pi * Double(bin) / Double(set.taps)
                    let angle = -omega * delaySamples
                    let cosAngle = cos(angle)
                    let sinAngle = sin(angle)
                    let re = real[bin] * cosAngle - imaginary[bin] * sinAngle
                    let im = real[bin] * sinAngle + imaginary[bin] * cosAngle
                    real[bin] = re
                    imaginary[bin] = im
                }
                fft.transform(real: &real, imaginary: &imaginary, inverse: true)
                for tap in 0..<set.taps {
                    output[base + tap] = Float(real[tap])
                }
            }
        }
        return try AEHRIRSet(
            provenance: set.provenance,
            sampleRate: set.sampleRate,
            directions: set.directions,
            taps: set.taps,
            impulseResponses: output,
            delays: set.delays
        )
    }
}

// MARK: - Headphone profiles

/// A validated or user-supplied headphone correction profile.
public struct AEHeadphoneTargetProfile: Codable, Sendable, Hashable, Identifiable {
    public enum Provenance: String, Codable, Sendable, CaseIterable, Hashable {
        case validatedMeasurement
        case userImported
        case genericOutput

        public var displayName: String {
            switch self {
            case .validatedMeasurement: "Validated Measurement"
            case .userImported: "User Imported"
            case .genericOutput: "Generic Output Profile"
            }
        }

        /// Only measurement-backed profiles may claim model-specific correction.
        public var permitsModelSpecificClaim: Bool { self == .validatedMeasurement }
    }

    public struct Band: Codable, Sendable, Hashable {
        public var frequencyHz: Double
        public var gainDB: Double

        public init(frequencyHz: Double, gainDB: Double) {
            self.frequencyHz = frequencyHz
            self.gainDB = gainDB
        }
    }

    public var id: String
    public var name: String
    public var provenance: Provenance
    public var bands: [Band]
    public var sourceReference: String?

    public init(id: String, name: String, provenance: Provenance, bands: [Band] = [], sourceReference: String? = nil) {
        self.id = id
        self.name = name
        self.provenance = provenance
        self.bands = bands
        self.sourceReference = sourceReference
    }

    public var disclosure: String {
        switch provenance {
        case .validatedMeasurement:
            "Validated measurement profile\(sourceReference.map { " · \($0)" } ?? "")."
        case .userImported:
            "User-imported correction curve. Accuracy depends on the source of the measurement."
        case .genericOutput:
            "Generic output correction. Not a measurement of this specific headphone."
        }
    }
}
