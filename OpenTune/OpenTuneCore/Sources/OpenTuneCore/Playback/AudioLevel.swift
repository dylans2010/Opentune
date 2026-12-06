import Foundation

/// User-selectable output level for the playback engine.
///
/// The level is applied as a linear gain stage inside `EffectsKernel` (and the
/// `EngineEffectsChain` fallback) and is followed by the peak limiter, so a boost
/// raises perceived loudness without clipping the waveform. `.low` is the neutral
/// setting and applies no gain.
public enum AudioLevel: String, CaseIterable, Codable, Sendable, Identifiable {
    case low
    case medium
    case max
    case ultraLoud

    public static let storageKey = "player.audioLevel"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .low: return String(localized: "Low")
        case .medium: return String(localized: "Medium")
        case .max: return String(localized: "Max")
        case .ultraLoud: return String(localized: "UltraLoud")
        }
    }

    /// Gain added before the limiter, in decibels.
    public var gainDb: Float {
        switch self {
        case .low: return 0
        case .medium: return 3
        case .max: return 6
        case .ultraLoud: return 20
        }
    }

    /// `true` when the level needs the peak limiter to stay below full scale.
    public var usesLimiter: Bool { gainDb > 0 }

    public var summary: String {
        switch self {
        case .low:
            return String(localized: "Original level with no added gain.")
        case .medium:
            return String(localized: "+3 dB with peak limiting.")
        case .max:
            return String(localized: "+6 dB with peak limiting.")
        case .ultraLoud:
            return String(localized: "+20 dB — roughly ten times the original amplitude — with peak limiting that keeps transients intact instead of clipping.")
        }
    }

    public static func stored(in defaults: UserDefaults = .standard) -> AudioLevel {
        guard let raw = defaults.string(forKey: storageKey),
              let level = AudioLevel(rawValue: raw) else {
            return .low
        }
        return level
    }
}
