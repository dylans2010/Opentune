import Foundation

// MARK: - Cartesian position

/// A point in the SDK's canonical, listener-centred Cartesian frame.
///
/// +X points right, +Y up, −Z forward. Units are metres.
public struct AEPosition3D: Codable, Sendable, Hashable {
    public var x: Double
    public var y: Double
    public var z: Double

    public init(x: Double, y: Double, z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }

    public var distance: Double { (x * x + y * y + z * z).squareRoot() }

    public var isFinite: Bool { x.isFinite && y.isFinite && z.isFinite }
}

// MARK: - Spherical position

/// A direction and distance in the canonical frame.
///
/// Azimuth is 0° straight ahead (−Z), +90° to the right (+X), and spans (−180°, +180°].
/// Elevation is −90° (below) … +90° (overhead). Distance is clamped to the supported 0.1…50 m.
public struct AESphericalPosition: Codable, Sendable, Hashable {
    public static let minimumDistance = 0.1
    public static let maximumDistance = 50.0

    public var azimuthDegrees: Double
    public var elevationDegrees: Double
    public var distanceMeters: Double

    public init(azimuthDegrees: Double, elevationDegrees: Double = 0, distanceMeters: Double = 1) {
        self.azimuthDegrees = azimuthDegrees
        self.elevationDegrees = elevationDegrees
        self.distanceMeters = distanceMeters
    }

    public var isValid: Bool {
        azimuthDegrees.isFinite && elevationDegrees.isFinite && distanceMeters.isFinite
            && elevationDegrees >= -90 && elevationDegrees <= 90
            && distanceMeters >= Self.minimumDistance && distanceMeters <= Self.maximumDistance
    }

    public func sanitized() -> AESphericalPosition {
        var copy = self
        copy.azimuthDegrees = AECoordinates.wrapDegrees(azimuthDegrees)
        copy.elevationDegrees = min(max(elevationDegrees, -90), 90)
        copy.distanceMeters = min(max(distanceMeters, Self.minimumDistance), Self.maximumDistance)
        return copy
    }

    public var unitVector: AEPosition3D { AECoordinates.cartesian(from: self).normalized() }
}

extension AEPosition3D {
    public func normalized() -> AEPosition3D {
        let length = distance
        guard length > 1e-12 else { return AEPosition3D(x: 0, y: 0, z: -1) }
        return AEPosition3D(x: x / length, y: y / length, z: z / length)
    }

    public static func + (lhs: AEPosition3D, rhs: AEPosition3D) -> AEPosition3D {
        AEPosition3D(x: lhs.x + rhs.x, y: lhs.y + rhs.y, z: lhs.z + rhs.z)
    }

    public static func - (lhs: AEPosition3D, rhs: AEPosition3D) -> AEPosition3D {
        AEPosition3D(x: lhs.x - rhs.x, y: lhs.y - rhs.y, z: lhs.z - rhs.z)
    }

    public static func * (lhs: AEPosition3D, rhs: Double) -> AEPosition3D {
        AEPosition3D(x: lhs.x * rhs, y: lhs.y * rhs, z: lhs.z * rhs)
    }

    public func dot(_ other: AEPosition3D) -> Double { x * other.x + y * other.y + z * other.z }

    public func cross(_ other: AEPosition3D) -> AEPosition3D {
        AEPosition3D(
            x: y * other.z - z * other.y,
            y: z * other.x - x * other.z,
            z: x * other.y - y * other.x
        )
    }
}

// MARK: - Coordinate conversions

public enum AECoordinates {
    /// Wraps an angle into (−180, 180].
    public static func wrapDegrees(_ degrees: Double) -> Double {
        guard degrees.isFinite else { return 0 }
        var value = degrees.truncatingRemainder(dividingBy: 360)
        if value > 180 { value -= 360 }
        if value <= -180 { value += 360 }
        return value
    }

    /// Exact bijective conversion from spherical to Cartesian.
    public static func cartesian(from spherical: AESphericalPosition) -> AEPosition3D {
        let azimuth = spherical.azimuthDegrees * .pi / 180
        let elevation = spherical.elevationDegrees * .pi / 180
        let horizontal = spherical.distanceMeters * cos(elevation)
        return AEPosition3D(
            x: horizontal * sin(azimuth),
            y: spherical.distanceMeters * sin(elevation),
            z: -horizontal * cos(azimuth)
        )
    }

    /// Inverse conversion. A listener-centred zero vector is reported as straight ahead at 0.1 m.
    public static func spherical(from cartesian: AEPosition3D) -> AESphericalPosition {
        guard cartesian.isFinite else {
            return AESphericalPosition(azimuthDegrees: 0, elevationDegrees: 0, distanceMeters: 1)
        }
        let radius = cartesian.distance
        guard radius > 1e-12 else {
            return AESphericalPosition(
                azimuthDegrees: 0,
                elevationDegrees: 0,
                distanceMeters: AESphericalPosition.minimumDistance
            )
        }
        let elevation = asin(min(max(cartesian.y / radius, -1), 1)) * 180 / .pi
        let azimuth = atan2(cartesian.x, -cartesian.z) * 180 / .pi
        return AESphericalPosition(
            azimuthDegrees: wrapDegrees(azimuth),
            elevationDegrees: elevation,
            distanceMeters: radius
        )
    }

    /// Rotates a direction around the listener's axes (yaw around up, pitch around right,
    /// roll around forward), in degrees. Applied as yaw, then pitch, then roll.
    public static func rotated(_ position: AESphericalPosition, yaw: Double, pitch: Double, roll: Double) -> AESphericalPosition {
        var vector = cartesian(from: position)
        let yawRadians = yaw * .pi / 180
        let pitchRadians = pitch * .pi / 180
        let rollRadians = roll * .pi / 180

        vector = AEPosition3D(
            x: vector.x * cos(yawRadians) + vector.z * sin(yawRadians),
            y: vector.y,
            z: -vector.x * sin(yawRadians) + vector.z * cos(yawRadians)
        )
        vector = AEPosition3D(
            x: vector.x,
            y: vector.y * cos(pitchRadians) - vector.z * sin(pitchRadians),
            z: vector.y * sin(pitchRadians) + vector.z * cos(pitchRadians)
        )
        vector = AEPosition3D(
            x: vector.x * cos(rollRadians) - vector.y * sin(rollRadians),
            y: vector.x * sin(rollRadians) + vector.y * cos(rollRadians),
            z: vector.z
        )
        var spherical = spherical(from: vector)
        spherical.distanceMeters = position.distanceMeters
        return spherical
    }
}

// MARK: - Distance and air modelling

/// Physically motivated level model for objects around the listener.
public struct AEDistanceModel: Codable, Sendable, Hashable {
    /// Distance at which the level is the object's nominal gain (metres).
    public var referenceDistanceMeters: Double
    /// Air absorption at 10 kHz for 10 m / 50 % relative humidity, in dB per metre.
    public var highFrequencyAbsorptionPerMeter: Double
    /// Near-field interaural level boost strength for sources closer than 1 m (0…1).
    public var nearFieldStrength: Double

    public init(
        referenceDistanceMeters: Double = 1,
        highFrequencyAbsorptionPerMeter: Double = 0.004,
        nearFieldStrength: Double = 0.5
    ) {
        self.referenceDistanceMeters = referenceDistanceMeters
        self.highFrequencyAbsorptionPerMeter = highFrequencyAbsorptionPerMeter
        self.nearFieldStrength = nearFieldStrength
    }

    /// Broadband gain in dB, including inverse-distance rolloff and a capped near-field boost.
    public func gainDB(atDistance distance: Double) -> Double {
        let clamped = min(max(distance, AESphericalPosition.minimumDistance), AESphericalPosition.maximumDistance)
        let reference = max(referenceDistanceMeters, AESphericalPosition.minimumDistance)
        var gain = 20 * log10(reference / clamped)
        if clamped < 1 {
            gain += nearFieldStrength * 6 * (1 - clamped)
        }
        return gain
    }

    /// High-shelf attenuation applied by air absorption at a distance, in dB (negative).
    public func airAbsorptionDB(atDistance distance: Double) -> Double {
        let clamped = min(max(distance, 0), AESphericalPosition.maximumDistance)
        return -highFrequencyAbsorptionPerMeter * clamped
    }
}
