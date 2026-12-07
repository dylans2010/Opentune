import Foundation
import AEFoundation
import AEFormat

// MARK: - Quaternion

/// Unit quaternion used for orientation automation and head tracking.
public struct AEQuaternion: Codable, Sendable, Hashable {
    public var x: Double
    public var y: Double
    public var z: Double
    public var w: Double

    public init(x: Double, y: Double, z: Double, w: Double) {
        self.x = x
        self.y = y
        self.z = z
        self.w = w
    }

    public init(yawDegrees: Double, pitchDegrees: Double, rollDegrees: Double) {
        let yaw = yawDegrees * .pi / 360
        let pitch = pitchDegrees * .pi / 360
        let roll = rollDegrees * .pi / 360
        let cy = cos(yaw), sy = sin(yaw)
        let cp = cos(pitch), sp = sin(pitch)
        let cr = cos(roll), sr = sin(roll)
        // Yaw around +Y, pitch around +X, roll around −Z (forward).
        self.init(
            x: sr * cp * cy - cr * sp * sy,
            y: cr * sp * cy + sr * cp * sy,
            z: cr * cp * sy - sr * sp * cy,
            w: cr * cp * cy + sr * sp * sy
        )
    }

    public static let identity = AEQuaternion(x: 0, y: 0, z: 0, w: 1)

    public var magnitude: Double { (x * x + y * y + z * z + w * w).squareRoot() }

    public func normalized() -> AEQuaternion {
        let length = magnitude
        guard length > 1e-12 else { return .identity }
        return AEQuaternion(x: x / length, y: y / length, z: z / length, w: w / length)
    }

    public func negated() -> AEQuaternion { AEQuaternion(x: -x, y: -y, z: -z, w: -w) }

    public func dot(_ other: AEQuaternion) -> Double {
        x * other.x + y * other.y + z * other.z + w * other.w
    }

    /// Shortest-path spherical linear interpolation.
    public func slerp(to other: AEQuaternion, t: Double) -> AEQuaternion {
        let clamped = min(max(t, 0), 1)
        var target = other
        var cosine = dot(target)
        if cosine < 0 {
            target = target.negated()
            cosine = -cosine
        }
        if cosine > 0.9995 {
            let blended = AEQuaternion(
                x: x + (target.x - x) * clamped,
                y: y + (target.y - y) * clamped,
                z: z + (target.z - z) * clamped,
                w: w + (target.w - w) * clamped
            )
            return blended.normalized()
        }
        let theta = acos(min(max(cosine, -1), 1))
        let sinTheta = sin(theta)
        guard sinTheta > 1e-12 else { return normalized() }
        let a = sin((1 - clamped) * theta) / sinTheta
        let b = sin(clamped * theta) / sinTheta
        return AEQuaternion(
            x: x * a + target.x * b,
            y: y * a + target.y * b,
            z: z * a + target.z * b,
            w: w * a + target.w * b
        ).normalized()
    }
}

// MARK: - Evaluated state

/// The interpolated state of one object at a specific instant.
public struct AESpatialKeyframeState: Sendable, Hashable {
    public var position: AESphericalPosition
    public var gainDB: Double
    public var spreadDegrees: Double
    public var orientation: AEQuaternion?

    public init(
        position: AESphericalPosition,
        gainDB: Double,
        spreadDegrees: Double,
        orientation: AEQuaternion? = nil
    ) {
        self.position = position
        self.gainDB = gainDB
        self.spreadDegrees = spreadDegrees
        self.orientation = orientation
    }

    public var linearGain: Double { pow(10, gainDB / 20) }
}

// MARK: - Timeline evaluator

/// Sample-accurate evaluation of OTML object automation.
///
/// Keyframe data is the container's own model (`AEObjectAutomation`), so authored automation and
/// cached automation share one binary representation (`AEChunkCodec`).
public struct AETimelineEvaluator: Sendable {
    private let tracks: [UInt16: [AEObjectKeyframe]]

    public init(tracks: [AEObjectAutomation]) {
        var byObject: [UInt16: [AEObjectKeyframe]] = [:]
        for track in tracks {
            byObject[track.objectID] = track.keyframes.sorted { $0.tick < $1.tick }
        }
        self.tracks = byObject
    }

    public init(scene: AESceneGraph) {
        self.init(tracks: scene.automation)
    }

    /// Encodes the automation tracks as an OTML chunk payload.
    public func encodeOTML() throws(AEError) -> Data {
        let ordered = tracks.keys.sorted().map { AEObjectAutomation(objectID: $0, keyframes: tracks[$0] ?? []) }
        return try AEChunkCodec.encodeAutomation(ordered)
    }

    public static func decodeOTML(_ data: Data) throws(AEError) -> [AEObjectAutomation] {
        try AEChunkCodec.decodeAutomation(data)
    }

    public var isEmpty: Bool { tracks.isEmpty }

    public func state(objectID: UInt16, tick: Int64) -> AESpatialKeyframeState? {
        guard let keyframes = tracks[objectID], !keyframes.isEmpty else { return nil }
        if keyframes.count == 1 || tick <= keyframes[0].tick {
            return Self.state(from: keyframes[0])
        }
        if tick >= keyframes[keyframes.count - 1].tick {
            return Self.state(from: keyframes[keyframes.count - 1])
        }

        // Binary search for the segment containing `tick`.
        var low = 0
        var high = keyframes.count - 1
        while high - low > 1 {
            let middle = (low + high) / 2
            if keyframes[middle].tick <= tick { low = middle } else { high = middle }
        }
        let a = keyframes[low]
        let b = keyframes[high]
        let span = Double(b.tick - a.tick)
        let t = span > 0 ? Double(tick - a.tick) / span : 0

        switch a.curve {
        case .step:
            return Self.state(from: a)
        case .linear:
            return Self.linear(a, b, t)
        case .cubicHermite:
            let previous = low > 0 ? keyframes[low - 1] : a
            let next = high + 1 < keyframes.count ? keyframes[high + 1] : b
            return Self.hermite(previous, a, b, next, t)
        case .slerp:
            return Self.spherical(a, b, t)
        }
    }

    public func state(objectID: UInt16, superclockTicks: Int64) -> AESpatialKeyframeState? {
        state(objectID: objectID, tick: superclockTicks)
    }

    // MARK: Interpolation

    private static func state(from keyframe: AEObjectKeyframe) -> AESpatialKeyframeState {
        AESpatialKeyframeState(
            position: AESphericalPosition(
                azimuthDegrees: Double(keyframe.azimuthDegrees),
                elevationDegrees: Double(keyframe.elevationDegrees),
                distanceMeters: Double(keyframe.distanceMeters)
            ).sanitized(),
            gainDB: Double(keyframe.gainDB),
            spreadDegrees: Double(keyframe.spreadDegrees)
        )
    }

    private static func linear(_ a: AEObjectKeyframe, _ b: AEObjectKeyframe, _ t: Double) -> AESpatialKeyframeState {
        let azimuth = Double(a.azimuthDegrees) + shortestDelta(Double(a.azimuthDegrees), Double(b.azimuthDegrees)) * t
        return AESpatialKeyframeState(
            position: AESphericalPosition(
                azimuthDegrees: Double(azimuth),
                elevationDegrees: lerp(Double(a.elevationDegrees), Double(b.elevationDegrees), t),
                distanceMeters: lerp(Double(a.distanceMeters), Double(b.distanceMeters), t)
            ).sanitized(),
            gainDB: lerp(Double(a.gainDB), Double(b.gainDB), t),
            spreadDegrees: lerp(Double(a.spreadDegrees), Double(b.spreadDegrees), t)
        )
    }

    private static func hermite(
        _ previous: AEObjectKeyframe,
        _ a: AEObjectKeyframe,
        _ b: AEObjectKeyframe,
        _ next: AEObjectKeyframe,
        _ t: Double
    ) -> AESpatialKeyframeState {
        let t2 = t * t
        let t3 = t2 * t
        let h00 = 2 * t3 - 3 * t2 + 1
        let h10 = t3 - 2 * t2 + t
        let h01 = -2 * t3 + 3 * t2
        let h11 = t3 - t2

        func value(_ get: (AEObjectKeyframe) -> Float, unwrapAzimuth: Bool = false) -> Double {
            let p0 = Double(get(previous))
            let p1 = Double(get(a))
            let p2 = Double(get(b))
            let p3 = Double(get(next))
            var m0 = 0.5 * (p2 - p0)
            var m1 = 0.5 * (p3 - p1)
            if unwrapAzimuth {
                // Unwrap neighbours onto the shortest path around p1 so interpolation never spins.
                let p0u = p1 + shortestDelta(p1, p0)
                let p2u = p1 + shortestDelta(p1, p2)
                let p3u = p2u + shortestDelta(p2, p3)
                m0 = 0.5 * (p2u - p0u)
                m1 = 0.5 * (p3u - p1)
                return h00 * p1 + h10 * m0 + h01 * p2u + h11 * m1
            }
            return h00 * p1 + h10 * m0 + h01 * p2 + h11 * m1
        }

        let azimuth = value(\.azimuthDegrees, unwrapAzimuth: true)
        return AESpatialKeyframeState(
            position: AESphericalPosition(
                azimuthDegrees: azimuth,
                elevationDegrees: value(\.elevationDegrees),
                distanceMeters: value(\.distanceMeters)
            ).sanitized(),
            gainDB: value(\.gainDB),
            spreadDegrees: min(max(value(\.spreadDegrees), 0), 360)
        )
    }

    private static func spherical(_ a: AEObjectKeyframe, _ b: AEObjectKeyframe, _ t: Double) -> AESpatialKeyframeState {
        let start = AEPosition3D(
            x: Double(a.azimuthDegrees),
            y: Double(a.elevationDegrees),
            z: Double(a.distanceMeters)
        )
        let end = AEPosition3D(
            x: Double(b.azimuthDegrees),
            y: Double(b.elevationDegrees),
            z: Double(b.distanceMeters)
        )
        // Interpolate unit directions with quaternion slerp expressed in direction space.
        let startDirection = AESphericalPosition(
            azimuthDegrees: Double(a.azimuthDegrees),
            elevationDegrees: Double(a.elevationDegrees),
            distanceMeters: Double(a.distanceMeters)
        ).unitVector
        let endDirection = AESphericalPosition(
            azimuthDegrees: Double(b.azimuthDegrees),
            elevationDegrees: Double(b.elevationDegrees),
            distanceMeters: Double(b.distanceMeters)
        ).unitVector
        let direction = slerpDirection(startDirection, endDirection, t)
        let spherical = AECoordinates.spherical(from: direction)
        return AESpatialKeyframeState(
            position: AESphericalPosition(
                azimuthDegrees: spherical.azimuthDegrees,
                elevationDegrees: spherical.elevationDegrees,
                distanceMeters: lerp(Double(a.distanceMeters), Double(b.distanceMeters), t)
            ).sanitized(),
            gainDB: lerp(Double(a.gainDB), Double(b.gainDB), t),
            spreadDegrees: lerp(Double(a.spreadDegrees), Double(b.spreadDegrees), t),
            orientation: AEQuaternion(
                x: start.x, y: start.y, z: start.z, w: 1
            ).slerp(
                to: AEQuaternion(x: end.x, y: end.y, z: end.z, w: 1),
                t: t
            )
        )
    }

    private static func slerpDirection(_ a: AEPosition3D, _ b: AEPosition3D, _ t: Double) -> AEPosition3D {
        let cosine = min(max(a.dot(b), -1), 1)
        let theta = acos(cosine)
        if theta < 1e-6 { return a }
        let sinTheta = sin(theta)
        guard sinTheta > 1e-12 else { return a }
        let wa = sin((1 - t) * theta) / sinTheta
        let wb = sin(t * theta) / sinTheta
        return (a * wa + b * wb).normalized()
    }

    private static func shortestDelta(_ from: Double, _ to: Double) -> Double {
        var delta = (to - from).truncatingRemainder(dividingBy: 360)
        if delta > 180 { delta -= 360 }
        if delta < -180 { delta += 360 }
        return delta
    }

    private static func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
}
