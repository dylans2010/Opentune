import Foundation
import MusicIntelligenceCXX

/// Version marker for the persisted intelligence schema.
public enum MusicIntelligenceVersion {
    public static let schema = 1
    public static let embedding = 1
}

/// Smoke-level access to the native kernels so the module always links.
public enum MusicIntelligenceNative {
    public static func decay(age: TimeInterval, halfLife: TimeInterval) -> Float {
        mi_kern_decay(age, halfLife)
    }
}
