import Foundation
import UIKit

// MARK: - Style context
//
// A snapshot of everything adaptive rules may test. Populated by
// `SKStyleKitHost` from the real player/system state — never fabricated.

struct SKStyleContext: Hashable, Sendable {
    var songID: String?
    var songTitle: String?
    var artist: String?
    var album: String?
    var playlistID: String?
    var genre: String?
    var durationSeconds: Double?
    var playbackRate: Double = 1.0
    var isPlaying = false
    var hourOfDay: Int = 0           // 0…23
    var isDarkAppearance = false
    var isLandscape = false
    var outputRoute: String?         // e.g. "headphones", "speaker", "bluetooth", "carplay", "airplay"
    var lowPowerMode = false
    var thermalState: Int = 0        // ProcessInfo.ThermalState raw value
    var batteryLevel: Float = -1     // -1 = unknown
    var reduceMotion = false
    var reduceTransparency = false
    var increaseContrast = false
    var artworkDominantHex: String?

    static func current() -> SKStyleContext {
        let comps = Calendar.current.dateComponents([.hour], from: Date())
        return SKStyleContext(hourOfDay: comps.hour ?? 0)
    }
}

// MARK: - Adaptive conditions

enum SKConditionKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case song, artist, album, playlist, genre, timeOfDay, darkAppearance,
         orientation, outputDevice, lowPower, thermalPressure, accessibility

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .song: return String(localized: "Song")
        case .artist: return String(localized: "Artist")
        case .album: return String(localized: "Album")
        case .playlist: return String(localized: "Playlist")
        case .genre: return String(localized: "Genre")
        case .timeOfDay: return String(localized: "Time of Day")
        case .darkAppearance: return String(localized: "System Appearance")
        case .orientation: return String(localized: "Orientation")
        case .outputDevice: return String(localized: "Audio Output")
        case .lowPower: return String(localized: "Low Power Mode")
        case .thermalPressure: return String(localized: "Thermal Pressure")
        case .accessibility: return String(localized: "Accessibility")
        }
    }
}

/// One testable condition. `value` interpretation depends on `kind`:
/// song/artist/album/playlist/genre match case-insensitively against the
/// context field; timeOfDay uses `min`/`max` as the hour range; booleans use
/// `flag`.
struct SKAdaptiveCondition: Codable, Hashable, Sendable, Identifiable {
    var id: String = UUID().uuidString
    var kind: SKConditionKind
    var value: String = ""
    var min: Double = 0
    var max: Double = 0
    var flag: Bool = true

    init(kind: SKConditionKind) {
        self.kind = kind
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        kind = try c.decode(SKConditionKind.self, forKey: .kind)
        value = try c.decodeIfPresent(String.self, forKey: .value) ?? ""
        min = try c.decodeIfPresent(Double.self, forKey: .min) ?? 0
        max = try c.decodeIfPresent(Double.self, forKey: .max) ?? 0
        flag = try c.decodeIfPresent(Bool.self, forKey: .flag) ?? true
    }

    func matches(_ context: SKStyleContext) -> Bool {
        switch kind {
        case .song:
            return match(context.songTitle) || match(context.songID)
        case .artist:
            return match(context.artist)
        case .album:
            return match(context.album)
        case .playlist:
            return match(context.playlistID)
        case .genre:
            return match(context.genre)
        case .timeOfDay:
            let hour = Double(context.hourOfDay)
            if min <= max {
                return hour >= min && hour < max
            }
            // Overnight range, e.g. 20–6.
            return hour >= min || hour < max
        case .darkAppearance:
            return context.isDarkAppearance == flag
        case .orientation:
            return context.isLandscape == flag
        case .outputDevice:
            return match(context.outputRoute)
        case .lowPower:
            return context.lowPowerMode == flag
        case .thermalPressure:
            return context.thermalState >= Int(min)
        case .accessibility:
            return context.reduceMotion == flag || context.increaseContrast == flag
        }
    }

    private func match(_ actual: String?) -> Bool {
        guard let actual, !value.isEmpty else { return false }
        return actual.localizedCaseInsensitiveContains(value)
    }
}

// MARK: - Automation rule

struct SKAutomationRule: Codable, Hashable, Sendable, Identifiable {
    var id: String = UUID().uuidString
    var name: String
    var enabled = true
    var priority: Int = 0               // higher wins
    var conditions: [SKAdaptiveCondition] = []
    var requireAllConditions = true
    var targetProfileID: String?
    /// Categories the rule may change; empty = whole profile.
    var categories: [SKStyleCategory] = []
    var fallbackProfileID: String?
    /// Scheduled activation window (hour-of-day range); nil = always live.
    var scheduleStartHour: Int?
    var scheduleEndHour: Int?
    var temporaryUntil: Date?

    init(name: String) {
        self.name = name
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? String(localized: "Rule")
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        priority = try c.decodeIfPresent(Int.self, forKey: .priority) ?? 0
        conditions = try c.decodeIfPresent([SKAdaptiveCondition].self, forKey: .conditions) ?? []
        requireAllConditions = try c.decodeIfPresent(Bool.self, forKey: .requireAllConditions) ?? true
        targetProfileID = try c.decodeIfPresent(String.self, forKey: .targetProfileID)
        categories = try c.decodeIfPresent([SKStyleCategory].self, forKey: .categories) ?? []
        fallbackProfileID = try c.decodeIfPresent(String.self, forKey: .fallbackProfileID)
        scheduleStartHour = try c.decodeIfPresent(Int.self, forKey: .scheduleStartHour)
        scheduleEndHour = try c.decodeIfPresent(Int.self, forKey: .scheduleEndHour)
        temporaryUntil = try c.decodeIfPresent(Date.self, forKey: .temporaryUntil)
    }

    func isLive(at date: Date = Date()) -> Bool {
        guard enabled else { return false }
        if let until = temporaryUntil, date > until { return false }
        if let start = scheduleStartHour, let end = scheduleEndHour {
            let hour = Calendar.current.component(.hour, from: date)
            if start <= end {
                guard hour >= start && hour < end else { return false }
            } else {
                guard hour >= start || hour < end else { return false }
            }
        }
        return true
    }

    func matches(_ context: SKStyleContext, at date: Date = Date()) -> Bool {
        guard isLive(at: date) else { return false }
        guard !conditions.isEmpty else { return true }
        if requireAllConditions {
            return conditions.allSatisfy { $0.matches(context) }
        }
        return conditions.contains { $0.matches(context) }
    }
}
