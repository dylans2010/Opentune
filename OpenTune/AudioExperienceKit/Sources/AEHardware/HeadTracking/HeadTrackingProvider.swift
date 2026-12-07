import Foundation
import AEFoundation

#if canImport(CoreMotion)
@preconcurrency import CoreMotion
#endif

// MARK: - Quaternion

/// A portable rotation quaternion (no simd dependency so the type stays testable everywhere).
public struct AESimdQuaternion: Sendable, Hashable, Codable {
    public var x: Double
    public var y: Double
    public var z: Double
    public var w: Double

    public static let identity = AESimdQuaternion(x: 0, y: 0, z: 0, w: 1)

    public init(x: Double, y: Double, z: Double, w: Double) {
        self.x = x
        self.y = y
        self.z = z
        self.w = w
    }

    /// Builds a Y-up rotation: yaw around +Y, pitch around +X, roll around +Z.
    public init(yawDegrees: Double, pitchDegrees: Double = 0, rollDegrees: Double = 0) {
        let yaw = yawDegrees * .pi / 360
        let pitch = pitchDegrees * .pi / 360
        let roll = rollDegrees * .pi / 360
        let yawRotation = AESimdQuaternion(x: 0, y: sin(yaw), z: 0, w: cos(yaw))
        let pitchRotation = AESimdQuaternion(x: sin(pitch), y: 0, z: 0, w: cos(pitch))
        let rollRotation = AESimdQuaternion(x: 0, y: 0, z: sin(roll), w: cos(roll))
        self = (yawRotation * pitchRotation * rollRotation).normalized
    }

    public var magnitude: Double {
        (x * x + y * y + z * z + w * w).squareRoot()
    }

    public var normalized: AESimdQuaternion {
        let length = magnitude
        guard length > 1e-12 else { return .identity }
        return AESimdQuaternion(x: x / length, y: y / length, z: z / length, w: w / length)
    }

    public func conjugated() -> AESimdQuaternion {
        AESimdQuaternion(x: -x, y: -y, z: -z, w: w)
    }

    public static func * (lhs: AESimdQuaternion, rhs: AESimdQuaternion) -> AESimdQuaternion {
        AESimdQuaternion(
            x: lhs.w * rhs.x + lhs.x * rhs.w + lhs.y * rhs.z - lhs.z * rhs.y,
            y: lhs.w * rhs.y - lhs.x * rhs.z + lhs.y * rhs.w + lhs.z * rhs.x,
            z: lhs.w * rhs.z + lhs.x * rhs.y - lhs.y * rhs.x + lhs.z * rhs.w,
            w: lhs.w * rhs.w - lhs.x * rhs.x - lhs.y * rhs.y - lhs.z * rhs.z
        )
    }

    /// Rotates a direction by this quaternion (Y-up rotation matrix).
    public func rotate(x: Double, y: Double, z: Double) -> (x: Double, y: Double, z: Double) {
        let q = normalized
        let xx = q.x * q.x, yy = q.y * q.y, zz = q.z * q.z
        let xy = q.x * q.y, xz = q.x * q.z, yz = q.y * q.z
        let wx = q.w * q.x, wy = q.w * q.y, wz = q.w * q.z
        let m11 = 1 - 2 * (yy + zz), m12 = 2 * (xy - wz), m13 = 2 * (xz + wy)
        let m21 = 2 * (xy + wz), m22 = 1 - 2 * (xx + zz), m23 = 2 * (yz - wx)
        let m31 = 2 * (xz - wy), m32 = 2 * (yz + wx), m33 = 1 - 2 * (xx + yy)
        return (
            m11 * x + m12 * y + m13 * z,
            m21 * x + m22 * y + m23 * z,
            m31 * x + m32 * y + m33 * z
        )
    }

    /// Yaw around the listener's up (+Y) axis, in degrees.
    public var yawDegrees: Double {
        let q = normalized
        let forwardX = 2 * (q.x * q.z + q.w * q.y)
        let forwardZ = 1 - 2 * (q.x * q.x + q.y * q.y)
        return atan2(forwardX, forwardZ) * 180 / .pi
    }

    public func slerp(to target: AESimdQuaternion, t: Double) -> AESimdQuaternion {
        let a = normalized
        var b = target.normalized
        var cosine = a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w
        if cosine < 0 {
            b = AESimdQuaternion(x: -b.x, y: -b.y, z: -b.z, w: -b.w)
            cosine = -cosine
        }
        let clamped = min(max(t, 0), 1)
        if cosine > 0.9995 {
            return AESimdQuaternion(
                x: a.x + (b.x - a.x) * clamped,
                y: a.y + (b.y - a.y) * clamped,
                z: a.z + (b.z - a.z) * clamped,
                w: a.w + (b.w - a.w) * clamped
            ).normalized
        }
        let theta = acos(min(max(cosine, -1), 1))
        let sinTheta = sin(theta)
        let weightA = sin((1 - clamped) * theta) / sinTheta
        let weightB = sin(clamped * theta) / sinTheta
        return AESimdQuaternion(
            x: a.x * weightA + b.x * weightB,
            y: a.y * weightA + b.y * weightB,
            z: a.z * weightA + b.z * weightB,
            w: a.w * weightA + b.w * weightB
        ).normalized
    }
}

// MARK: - Updates

public struct AEHeadTrackingUpdate: Sendable, Hashable {
    /// Rotation relative to the captured reference orientation, in the listener frame.
    public var quaternion: AESimdQuaternion
    public var timestamp: TimeInterval
    public var isTracked: Bool

    public init(quaternion: AESimdQuaternion, timestamp: TimeInterval, isTracked: Bool) {
        self.quaternion = quaternion
        self.timestamp = timestamp
        self.isTracked = isTracked
    }
}

public enum AEHeadTrackingAvailability: Sendable, Hashable {
    case available
    case unavailable(reason: String)

    public var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }

    public var displayName: String {
        switch self {
        case .available: "Available"
        case .unavailable(let reason): reason
        }
    }
}

// MARK: - Provider

/// Head-tracking provider backed by `CMHeadphoneMotionManager` where the OS exposes it.
///
/// The manager itself lives behind `CoreMotion`; the smoothing, reference capture, recentering and
/// auto-recenter math is portable and unit tested.
public final class HeadTrackingProvider: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: AsyncStream<AEHeadTrackingUpdate>.Continuation?
    private var smoothed = AESimdQuaternion.identity
    private var reference = AESimdQuaternion.identity
    private var running = false
    private var offAxisSeconds: TimeInterval = 0
    private var lastTimestamp: TimeInterval?
    private var lastReportTimestamp: TimeInterval?
    private var current = AESimdQuaternion.identity
    private var motionLink: AnyObject?

    /// One-pole SLERP weight applied to each incoming sample. Lower is smoother.
    public var smoothingFactor: Double = 0.22
    /// Slowly rotates the reference toward sustained turns so the user does not end up facing away.
    public var autoRecenterEnabled = true
    /// Yaw magnitude that starts the auto-recenter timer.
    public var autoRecenterThresholdDegrees: Double = 55
    /// How long the listener must hold that yaw before auto-recentering.
    public var autoRecenterDelay: TimeInterval = 3

    public init() {}

    deinit {
        stop()
    }

    public static var availability: AEHeadTrackingAvailability {
        #if canImport(CoreMotion)
        if #available(iOS 14.0, macOS 14.0, *) {
            let manager = CMHeadphoneMotionManager()
            return manager.isDeviceMotionAvailable
                ? .available
                : .unavailable(reason: "No head-tracking headphones are connected.")
        }
        #endif
        return .unavailable(reason: "Head tracking requires compatible headphones and CoreMotion.")
    }

    public var isAvailable: Bool { Self.availability.isAvailable }

    public var isRunning: Bool {
        lock.lock(); defer { lock.unlock() }
        return running
    }

    public var currentQuaternion: AESimdQuaternion {
        lock.lock(); defer { lock.unlock() }
        return current
    }

    /// Emits orientation updates relative to the latest reference. Yields the current value first.
    public func updates() -> AsyncStream<AEHeadTrackingUpdate> {
        AsyncStream(bufferingPolicy: .bufferingNewest(4)) { continuation in
            lock.lock()
            self.continuation = continuation
            let snapshot = current
            let tracked = running
            lock.unlock()
            continuation.yield(AEHeadTrackingUpdate(quaternion: snapshot, timestamp: 0, isTracked: tracked))
            continuation.onTermination = { [weak self] _ in
                self?.lock.lock()
                self?.continuation = nil
                self?.lock.unlock()
            }
        }
    }

    public func start() throws(AEError) {
        #if canImport(CoreMotion)
        if #available(iOS 14.0, macOS 14.0, *) {
            let manager = CMHeadphoneMotionManager()
            guard manager.isDeviceMotionAvailable else {
                throw .capability("No head-tracking headphones are connected.")
            }
            lock.lock()
            if running {
                lock.unlock()
                return
            }
            let link = HeadTrackingMotionLink(provider: self)
            motionLink = link
            running = true
            lock.unlock()
            link.start()
            return
        }
        #endif
        throw .capability("Head tracking requires compatible headphones and CoreMotion.")
    }

    public func stop() {
        lock.lock()
        let link = motionLink
        motionLink = nil
        running = false
        continuation?.finish()
        continuation = nil
        lock.unlock()
        #if canImport(CoreMotion)
        if #available(iOS 14.0, macOS 14.0, *) {
            (link as? HeadTrackingMotionLink)?.stop()
        }
        #endif
    }

    /// Captures the current smoothed orientation as forward and resets the reported rotation.
    public func recenter() {
        lock.lock()
        reference = smoothed
        current = .identity
        offAxisSeconds = 0
        let continuation = self.continuation
        let running = self.running
        lock.unlock()
        continuation?.yield(AEHeadTrackingUpdate(quaternion: .identity, timestamp: 0, isTracked: running))
    }

    /// Feeds one raw orientation into the smoothing / reference pipeline.
    ///
    /// Exposed for tests and for a host that already owns a motion source.
    public func ingest(_ quaternion: AESimdQuaternion, timestamp: TimeInterval) {
        lock.lock()
        let target = quaternion.normalized
        if lastTimestamp == nil {
            smoothed = target
            reference = target
        } else {
            smoothed = smoothed.slerp(to: target, t: min(max(smoothingFactor, 0.01), 1))
        }
        lastTimestamp = timestamp

        var relative = (reference.conjugated() * smoothed).normalized
        let yaw = abs(relative.yawDegrees)

        if autoRecenterEnabled {
            let delta = max(0, timestamp - (lastReportTimestamp ?? timestamp))
            if yaw > autoRecenterThresholdDegrees {
                offAxisSeconds += delta
                if offAxisSeconds >= autoRecenterDelay {
                    // Drift the forward reference toward the current heading at a gentle rate.
                    reference = reference.slerp(to: smoothed, t: 0.02)
                    offAxisSeconds = max(0, autoRecenterDelay - 0.5)
                    relative = (reference.conjugated() * smoothed).normalized
                }
            } else {
                offAxisSeconds = 0
            }
        }
        lastReportTimestamp = timestamp
        current = relative

        let continuation = self.continuation
        let running = self.running
        lock.unlock()

        continuation?.yield(AEHeadTrackingUpdate(quaternion: relative, timestamp: timestamp, isTracked: running))
    }
}

// MARK: - CoreMotion link

#if canImport(CoreMotion)
@available(iOS 14.0, macOS 14.0, *)
private final class HeadTrackingMotionLink: NSObject, CMHeadphoneMotionManagerDelegate, @unchecked Sendable {
    private let manager = CMHeadphoneMotionManager()
    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInteractive
        return queue
    }()
    private weak var provider: HeadTrackingProvider?

    init(provider: HeadTrackingProvider) {
        self.provider = provider
        super.init()
    }

    func start() {
        manager.delegate = self
        manager.startDeviceMotionUpdates(to: queue) { [weak self] motion, _ in
            guard let self, let motion else { return }
            let attitude = motion.attitude.quaternion
            self.provider?.ingest(
                AESimdQuaternion(x: attitude.x, y: attitude.y, z: attitude.z, w: attitude.w),
                timestamp: motion.timestamp
            )
        }
    }

    func stop() {
        manager.stopDeviceMotionUpdates()
        manager.delegate = nil
    }

    func headphoneMotionManagerDidConnect(_ manager: CMHeadphoneMotionManager) {}
    func headphoneMotionManagerDidDisconnect(_ manager: CMHeadphoneMotionManager) {}
}
#endif
