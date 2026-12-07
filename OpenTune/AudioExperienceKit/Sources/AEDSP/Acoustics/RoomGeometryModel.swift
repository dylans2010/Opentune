import AEFoundation
import Foundation

// MARK: - Materials

/// Wall materials with octave-band absorption coefficients.
public enum AEWallMaterial: String, Codable, Sendable, CaseIterable, Hashable {
    case wood
    case fabric
    case plaster
    case concrete
    case glass

    public var displayName: String {
        switch self {
        case .wood: "Wood"
        case .fabric: "Fabric"
        case .plaster: "Plaster"
        case .concrete: "Concrete"
        case .glass: "Glass"
        }
    }

    /// Absorption coefficient at the given octave-band centre, 0 (reflective) ... 1 (absorbing).
    public func absorption(atFrequency frequency: Double) -> Double {
        // Published, rounded octave-band coefficients for each material class.
        let table: [Double]
        switch self {
        case .wood: table = [0.15, 0.11, 0.10, 0.07, 0.06, 0.07, 0.09]
        case .fabric: table = [0.10, 0.20, 0.35, 0.45, 0.50, 0.55, 0.60]
        case .plaster: table = [0.02, 0.02, 0.03, 0.03, 0.04, 0.05, 0.05]
        case .concrete: table = [0.01, 0.01, 0.02, 0.02, 0.02, 0.03, 0.04]
        case .glass: table = [0.18, 0.06, 0.04, 0.03, 0.02, 0.02, 0.02]
        }
        let centres: [Double] = [125, 250, 500, 1_000, 2_000, 4_000, 8_000]
        guard frequency > centres[0] else { return table[0] }
        for index in 0..<(centres.count - 1) where frequency <= centres[index + 1] {
            let low = centres[index], high = centres[index + 1]
            let fraction = (frequency - low) / (high - low)
            return table[index] + (table[index + 1] - table[index]) * fraction
        }
        return table[table.count - 1]
    }

    /// Average absorption used by the image-source model.
    public var averageAbsorption: Double {
        let centres: [Double] = [125, 250, 500, 1_000, 2_000, 4_000, 8_000]
        return centres.map { absorption(atFrequency: $0) }.reduce(0, +) / Double(centres.count)
    }
}

// MARK: - Presets

public enum AERoomPreset: String, Codable, Sendable, CaseIterable, Hashable {
    case original
    case studio
    case intimate
    case concert
    case theater
    case arena
    case custom

    public var displayName: String {
        switch self {
        case .original: "Original"
        case .studio: "Studio Reference"
        case .intimate: "Intimate Lounge"
        case .concert: "Concert Hall"
        case .theater: "Acoustic Theater"
        case .arena: "Live Arena"
        case .custom: "Custom Room"
        }
    }
}

public struct AERoomGeometry: Codable, Sendable, Hashable {
    public var widthMeters: Double
    public var depthMeters: Double
    public var heightMeters: Double
    public var material: AEWallMaterial

    public init(widthMeters: Double, depthMeters: Double, heightMeters: Double, material: AEWallMaterial) {
        self.widthMeters = min(max(widthMeters, 2), 120)
        self.depthMeters = min(max(depthMeters, 2), 120)
        self.heightMeters = min(max(heightMeters, 2), 40)
        self.material = material
    }

    public var volumeCubicMeters: Double { widthMeters * depthMeters * heightMeters }
    public var longestDimension: Double { max(widthMeters, depthMeters, heightMeters) }
}

/// A complete acoustic environment profile.
public struct AERoomProfile: Codable, Sendable, Hashable {
    public var preset: AERoomPreset
    public var geometry: AERoomGeometry
    public var rt60LowSeconds: Double
    public var rt60MidSeconds: Double
    public var rt60HighSeconds: Double
    public var preDelayMilliseconds: Double
    public var diffusion: Double
    public var isEnabled: Bool

    public init(
        preset: AERoomPreset,
        geometry: AERoomGeometry,
        rt60LowSeconds: Double,
        rt60MidSeconds: Double,
        rt60HighSeconds: Double,
        preDelayMilliseconds: Double,
        diffusion: Double,
        isEnabled: Bool = true
    ) {
        self.preset = preset
        self.geometry = geometry
        self.rt60LowSeconds = rt60LowSeconds
        self.rt60MidSeconds = rt60MidSeconds
        self.rt60HighSeconds = rt60HighSeconds
        self.preDelayMilliseconds = preDelayMilliseconds
        self.diffusion = min(max(diffusion, 0), 1)
        self.isEnabled = isEnabled
    }

    public var displaySummary: String {
        String(
            format: "%@ · %.0f×%.0f×%.0f m · RT60 %.1f s",
            preset.displayName,
            geometry.widthMeters,
            geometry.depthMeters,
            geometry.heightMeters,
            rt60MidSeconds
        )
    }
}

/// Preset geometry and reverberation values. The presets are engineering starting points, not
/// measurements of any specific real venue.
public enum RoomGeometryModel {

    public static func profile(for preset: AERoomPreset) -> AERoomProfile {
        switch preset {
        case .original:
            return AERoomProfile(
                preset: .original,
                geometry: AERoomGeometry(widthMeters: 10, depthMeters: 12, heightMeters: 4, material: .plaster),
                rt60LowSeconds: 0.2,
                rt60MidSeconds: 0.2,
                rt60HighSeconds: 0.15,
                preDelayMilliseconds: 0,
                diffusion: 0,
                isEnabled: false
            )
        case .studio:
            return AERoomProfile(
                preset: .studio,
                geometry: AERoomGeometry(widthMeters: 7, depthMeters: 9, heightMeters: 3.2, material: .fabric),
                rt60LowSeconds: 0.30,
                rt60MidSeconds: 0.24,
                rt60HighSeconds: 0.18,
                preDelayMilliseconds: 8,
                diffusion: 0.55
            )
        case .intimate:
            return AERoomProfile(
                preset: .intimate,
                geometry: AERoomGeometry(widthMeters: 9, depthMeters: 12, heightMeters: 4, material: .wood),
                rt60LowSeconds: 0.72,
                rt60MidSeconds: 0.62,
                rt60HighSeconds: 0.48,
                preDelayMilliseconds: 14,
                diffusion: 0.62
            )
        case .concert:
            return AERoomProfile(
                preset: .concert,
                geometry: AERoomGeometry(widthMeters: 24, depthMeters: 36, heightMeters: 14, material: .plaster),
                rt60LowSeconds: 2.2,
                rt60MidSeconds: 1.9,
                rt60HighSeconds: 1.25,
                preDelayMilliseconds: 28,
                diffusion: 0.78
            )
        case .theater:
            return AERoomProfile(
                preset: .theater,
                geometry: AERoomGeometry(widthMeters: 18, depthMeters: 26, heightMeters: 10, material: .fabric),
                rt60LowSeconds: 1.5,
                rt60MidSeconds: 1.25,
                rt60HighSeconds: 0.75,
                preDelayMilliseconds: 22,
                diffusion: 0.72
            )
        case .arena:
            return AERoomProfile(
                preset: .arena,
                geometry: AERoomGeometry(widthMeters: 60, depthMeters: 85, heightMeters: 28, material: .concrete),
                rt60LowSeconds: 3.6,
                rt60MidSeconds: 3.1,
                rt60HighSeconds: 1.9,
                preDelayMilliseconds: 42,
                diffusion: 0.86
            )
        case .custom:
            return AERoomProfile(
                preset: .custom,
                geometry: AERoomGeometry(widthMeters: 14, depthMeters: 20, heightMeters: 6, material: .wood),
                rt60LowSeconds: 1.0,
                rt60MidSeconds: 0.85,
                rt60HighSeconds: 0.6,
                preDelayMilliseconds: 18,
                diffusion: 0.65
            )
        }
    }

    public static func custom(
        width: Double,
        depth: Double,
        height: Double,
        material: AEWallMaterial,
        rt60Mid: Double
    ) -> AERoomProfile {
        let geometry = AERoomGeometry(widthMeters: width, depthMeters: depth, heightMeters: height, material: material)
        let mid = min(max(rt60Mid, 0.1), 6)
        return AERoomProfile(
            preset: .custom,
            geometry: geometry,
            rt60LowSeconds: mid * 1.15,
            rt60MidSeconds: mid,
            rt60HighSeconds: mid * 0.7,
            preDelayMilliseconds: max(6, geometry.longestDimension / 343 * 1_000 * 0.4),
            diffusion: 0.65
        )
    }

    /// Sabine estimate of RT60 for a room with the profile's material, exposed for diagnostics.
    public static func sabineRT60(geometry: AERoomGeometry, frequency: Double = 1_000) -> Double {
        let surface = 2 * (geometry.widthMeters * geometry.depthMeters
            + geometry.widthMeters * geometry.heightMeters
            + geometry.depthMeters * geometry.heightMeters)
        let absorption = surface * geometry.material.absorption(atFrequency: frequency)
        guard absorption > 0.01 else { return 12 }
        return 0.161 * geometry.volumeCubicMeters / absorption
    }
}
