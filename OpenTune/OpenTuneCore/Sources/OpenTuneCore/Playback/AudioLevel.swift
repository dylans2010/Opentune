import Foundation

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
        case .max: return String(localized: "High")
        case .ultraLoud: return String(localized: "UltraLoud")
        }
    }

    public var gainDb: Float {
        switch self {
        case .low: return 0
        case .medium: return 3
        case .max: return 6
        case .ultraLoud: return 24
        }
    }

    public var usesLimiter: Bool { gainDb > 0 }

    public var maximizerDrive: Float { self == .ultraLoud ? 1 : 0 }

    public var summary: String {
        switch self {
        case .low:
            return String(localized: "Original level.")
        case .medium:
            return String(localized: "A little louder.")
        case .max:
            return String(localized: "Noticeably louder.")
        case .ultraLoud:
            return String(localized: "Loudest setting. A multiband maximizer densifies every part of the song and per-band look-ahead limiters keep transients clean, tuned for headphones.")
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

public enum AudioOutputVoicing: Int, Sendable, CaseIterable {
    case generic = 0
    case headphones = 1
    case builtInSpeaker = 2

    public var title: String {
        switch self {
        case .generic: return String(localized: "Output")
        case .headphones: return String(localized: "Headphones")
        case .builtInSpeaker: return String(localized: "Speaker")
        }
    }
}
