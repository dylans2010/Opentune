import AEFoundation
import CAEDSP
import Foundation

/// One early reflection in listener coordinates.
public struct AEEarlyReflection: Sendable, Hashable, Identifiable {
    public var id: Int
    public var delaySeconds: Double
    public var azimuthDegrees: Double
    public var elevationDegrees: Double
    public var gain: Double
    public var order: Int

    public init(
        id: Int,
        delaySeconds: Double,
        azimuthDegrees: Double,
        elevationDegrees: Double,
        gain: Double,
        order: Int
    ) {
        self.id = id
        self.delaySeconds = delaySeconds
        self.azimuthDegrees = azimuthDegrees
        self.elevationDegrees = elevationDegrees
        self.gain = gain
        self.order = order
    }

    public var delayMilliseconds: Double { delaySeconds * 1_000 }
}

/// Shoebox image-source early-reflection calculator backed by the real-time kernel.
public enum ImageSourceCalculator {

    /// Positions are metres in a right-handed room frame; the listener is the origin of the
    /// returned directions. Reflections are sorted by delay.
    public static func reflections(
        geometry: AERoomGeometry,
        source: (x: Double, y: Double, z: Double),
        listener: (x: Double, y: Double, z: Double),
        maximumOrder: Int = 2,
        absorption: Double? = nil,
        limit: Int = 64
    ) -> [AEEarlyReflection] {
        guard limit > 0 else { return [] }
        guard let model = ae_image_source_create(
            geometry.widthMeters,
            geometry.depthMeters,
            geometry.heightMeters,
            Int32(min(max(maximumOrder, 1), 3))
        ) else {
            return []
        }
        defer { ae_image_source_destroy(model) }

        let wallAbsorption = absorption ?? geometry.material.averageAbsorption
        var output = [ae_early_reflection](
            repeating: ae_early_reflection(delay_seconds: 0, azimuth_deg: 0, elevation_deg: 0, gain: 0, reflection_order: 0),
            count: limit
        )
        let count = output.withUnsafeMutableBufferPointer { buffer in
            ae_image_source_generate(
                model,
                source.x, source.y, source.z,
                listener.x, listener.y, listener.z,
                min(max(wallAbsorption, 0), 0.99),
                buffer.baseAddress,
                Int32(buffer.count)
            )
        }
        guard count > 0 else { return [] }
        return output.prefix(Int(count)).enumerated().map { index, reflection in
            AEEarlyReflection(
                id: index,
                delaySeconds: reflection.delay_seconds,
                azimuthDegrees: reflection.azimuth_deg,
                elevationDegrees: reflection.elevation_deg,
                gain: reflection.gain,
                order: Int(reflection.reflection_order)
            )
        }
    }

    /// Convenience: reflections for a centred listener and a source two metres in front.
    public static func reflections(for profile: AERoomProfile, maximumOrder: Int = 2) -> [AEEarlyReflection] {
        let geometry = profile.geometry
        return reflections(
            geometry: geometry,
            source: (geometry.widthMeters / 2, 2, 1.2),
            listener: (geometry.widthMeters / 2, geometry.depthMeters / 2, 1.2),
            maximumOrder: maximumOrder,
            absorption: geometry.material.averageAbsorption
        )
    }

    /// Early decay energy (0...1) derived from the taps, useful for UI meters.
    public static func earlyEnergy(_ reflections: [AEEarlyReflection]) -> Double {
        let window = reflections.filter { $0.delaySeconds <= 0.08 }
        let energy = window.reduce(0) { $0 + $1.gain * $1.gain }
        return min(1, energy / 4)
    }
}
