import Foundation
import AEFoundation
import AESpatial

// MARK: - Stem model

/// An in-memory stem: non-interleaved sample planes at the session sample rate.
///
/// Native stems come from an artist-authored `.ae` container; estimated stems come from the host
/// separation provider. The studio never upgrades one into the other.
public struct AEStudioStem: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    /// Semantic role (`Vocals`, `Drums`, `Bass`, `Other`, an artist-defined label …).
    public var role: String
    public var name: String
    public var origin: AEStemOrigin
    public var modelVersion: String?
    /// Non-interleaved planes. Every plane has the same length.
    public var channels: [[Double]]

    public init(
        id: String,
        role: String,
        name: String,
        origin: AEStemOrigin,
        modelVersion: String? = nil,
        channels: [[Double]]
    ) {
        self.id = id
        self.role = role
        self.name = name
        self.origin = origin
        self.modelVersion = modelVersion
        self.channels = channels
    }

    public var frameCount: Int { channels.first?.count ?? 0 }
    public var channelCount: Int { channels.count }

    public var isValid: Bool {
        !id.isEmpty && !role.isEmpty && !channels.isEmpty
            && channels.allSatisfy { $0.count == frameCount }
    }
}

// MARK: - Mix settings

/// Per-stem mix state. Persisted inside presets; never mutates the stem audio.
public struct AEStemMixSettings: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    /// −120 dB is treated as −∞ (silence) without relying on infinity in JSON.
    public var gainDB: Double
    public var pan: Double
    public var isMuted: Bool
    public var isSoloed: Bool
    public var isEnabled: Bool
    public var eqLowDB: Double
    public var eqMidDB: Double
    public var eqHighDB: Double
    /// How much of this stem is sent to the acoustic room bus (0…1).
    public var roomSend: Double
    public var position: AESphericalPosition?

    public init(
        id: String,
        gainDB: Double = 0,
        pan: Double = 0,
        isMuted: Bool = false,
        isSoloed: Bool = false,
        isEnabled: Bool = true,
        eqLowDB: Double = 0,
        eqMidDB: Double = 0,
        eqHighDB: Double = 0,
        roomSend: Double = 0,
        position: AESphericalPosition? = nil
    ) {
        self.id = id
        self.gainDB = min(max(gainDB, -120), 6)
        self.pan = min(max(pan, -1), 1)
        self.isMuted = isMuted
        self.isSoloed = isSoloed
        self.isEnabled = isEnabled
        self.eqLowDB = min(max(eqLowDB, -18), 18)
        self.eqMidDB = min(max(eqMidDB, -18), 18)
        self.eqHighDB = min(max(eqHighDB, -18), 18)
        self.roomSend = min(max(roomSend, 0), 1)
        self.position = position
    }

    private enum CodingKeys: String, CodingKey {
        case id, gainDB, pan, isMuted, isSoloed, isEnabled, eqLowDB, eqMidDB, eqHighDB, roomSend, position
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        gainDB = try c.decodeIfPresent(Double.self, forKey: .gainDB) ?? 0
        pan = try c.decodeIfPresent(Double.self, forKey: .pan) ?? 0
        isMuted = try c.decodeIfPresent(Bool.self, forKey: .isMuted) ?? false
        isSoloed = try c.decodeIfPresent(Bool.self, forKey: .isSoloed) ?? false
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        eqLowDB = try c.decodeIfPresent(Double.self, forKey: .eqLowDB) ?? 0
        eqMidDB = try c.decodeIfPresent(Double.self, forKey: .eqMidDB) ?? 0
        eqHighDB = try c.decodeIfPresent(Double.self, forKey: .eqHighDB) ?? 0
        roomSend = try c.decodeIfPresent(Double.self, forKey: .roomSend) ?? 0
        position = try c.decodeIfPresent(AESphericalPosition.self, forKey: .position)
    }

    /// Linear gain, with −120 dB mapped to silence.
    public var linearGain: Double {
        gainDB <= -120 ? 0 : pow(10, gainDB / 20)
    }

    public var isAudible: Bool { isEnabled && !isMuted && gainDB > -120 }
}

// MARK: - Biquad

/// A double-precision direct-form I biquad with per-channel state, used by the 3-band strip.
struct AESimpleBiquad: Sendable {
    var b0 = 1.0
    var b1 = 0.0
    var b2 = 0.0
    var a1 = 0.0
    var a2 = 0.0

    mutating func setPeaking(sampleRate: Double, frequency: Double, gainDB: Double, q: Double = 0.9) {
        guard sampleRate > 0, frequency > 0, frequency < sampleRate * 0.49 else { reset(); return }
        let a = pow(10, gainDB / 40)
        let w0 = 2 * Double.pi * frequency / sampleRate
        let alpha = sin(w0) / (2 * max(q, 0.1))
        let cosW = cos(w0)
        let a0 = 1 + alpha / a
        b0 = (1 + alpha * a) / a0
        b1 = (-2 * cosW) / a0
        b2 = (1 - alpha * a) / a0
        a1 = (-2 * cosW) / a0
        a2 = (1 - alpha / a) / a0
    }

    mutating func setLowShelf(sampleRate: Double, frequency: Double, gainDB: Double) {
        guard sampleRate > 0, frequency > 0, frequency < sampleRate * 0.49 else { reset(); return }
        let a = pow(10, gainDB / 40)
        let w0 = 2 * Double.pi * frequency / sampleRate
        let cosW = cos(w0)
        let sinW = sin(w0)
        let alpha = sinW / 2 * (2.0).squareRoot()
        let twoSqrtAAlpha = 2 * a.squareRoot() * alpha
        let a0 = (a + 1) + (a - 1) * cosW + twoSqrtAAlpha
        b0 = a * ((a + 1) - (a - 1) * cosW + twoSqrtAAlpha) / a0
        b1 = 2 * a * ((a - 1) - (a + 1) * cosW) / a0
        b2 = a * ((a + 1) - (a - 1) * cosW - twoSqrtAAlpha) / a0
        a1 = -2 * ((a - 1) + (a + 1) * cosW) / a0
        a2 = ((a + 1) + (a - 1) * cosW - twoSqrtAAlpha) / a0
    }

    mutating func setHighShelf(sampleRate: Double, frequency: Double, gainDB: Double) {
        guard sampleRate > 0, frequency > 0, frequency < sampleRate * 0.49 else { reset(); return }
        let a = pow(10, gainDB / 40)
        let w0 = 2 * Double.pi * frequency / sampleRate
        let cosW = cos(w0)
        let sinW = sin(w0)
        let alpha = sinW / 2 * (2.0).squareRoot()
        let twoSqrtAAlpha = 2 * a.squareRoot() * alpha
        let a0 = (a + 1) - (a - 1) * cosW + twoSqrtAAlpha
        b0 = a * ((a + 1) + (a - 1) * cosW + twoSqrtAAlpha) / a0
        b1 = -2 * a * ((a - 1) + (a + 1) * cosW) / a0
        b2 = a * ((a + 1) + (a - 1) * cosW - twoSqrtAAlpha) / a0
        a1 = 2 * ((a - 1) - (a + 1) * cosW) / a0
        a2 = ((a + 1) - (a - 1) * cosW - twoSqrtAAlpha) / a0
    }

    mutating func reset() {
        b0 = 1; b1 = 0; b2 = 0; a1 = 0; a2 = 0
    }

    func process(_ input: UnsafePointer<Double>, _ output: UnsafeMutablePointer<Double>, frames: Int, state: UnsafeMutablePointer<Double>) {
        var x1 = state[0], x2 = state[1], y1 = state[2], y2 = state[3]
        for frame in 0..<frames {
            let x = input[frame]
            let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
            x2 = x1; x1 = x
            y2 = y1; y1 = y
            output[frame] = y
        }
        state[0] = x1; state[1] = x2; state[2] = y1; state[3] = y2
    }
}
