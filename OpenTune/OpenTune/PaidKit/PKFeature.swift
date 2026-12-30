import Foundation

/// A premium capability. Identifiers are dynamic strings from the backend;
/// the static entries register likely future paid features for existing
/// Listenify systems without changing their current access.
struct PKFeature: Codable, Hashable, Identifiable, Sendable {
    let id: String
    var name: String
    var description: String
    var icon: String
    var category: String
    var isEnabled: Bool
    var config: [String: PKJSONValue]?

    init(
        id: String,
        name: String? = nil,
        description: String = "",
        icon: String = "sparkles",
        category: String = "general",
        isEnabled: Bool = true,
        config: [String: PKJSONValue]? = nil
    ) {
        self.id = id
        self.name = name ?? id
        self.description = description
        self.icon = icon
        self.category = category
        self.isEnabled = isEnabled
        self.config = config
    }

    enum CodingKeys: String, CodingKey {
        case id, name, description, icon, category, config
        case isEnabled = "is_enabled"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = try c.decode(String.self, forKey: .id)
        self.id = id
        self.name = try c.decodeIfPresent(String.self, forKey: .name) ?? id
        self.description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        self.icon = try c.decodeIfPresent(String.self, forKey: .icon) ?? "sparkles"
        self.category = try c.decodeIfPresent(String.self, forKey: .category) ?? "general"
        self.isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        self.config = try c.decodeIfPresent([String: PKJSONValue].self, forKey: .config)
    }

    // Registered potential paid capabilities. Access to the existing
    // features they represent is not restricted in this implementation.
    static let advancedStyleKit = PKFeature(id: "stylekit", name: "Advanced StyleKit", description: "Advanced customization profiles, bindings and style tools.", icon: "paintpalette.fill", category: "appearance")
    static let audioExperience = PKFeature(id: "audio_experience", name: "Audio Experience", description: "Personalized audio profiles and enhanced listening analysis.", icon: "waveform.badge.plus", category: "audio")
    static let axDJ = PKFeature(id: "ax_dj", name: "AX DJ", description: "AI-guided DJ sessions with adaptive transitions.", icon: "music.mic", category: "intelligence")
    static let sing = PKFeature(id: "sing", name: "Sing", description: "Vocal separation and sing-along controls.", icon: "music.microphone", category: "playback")
    static let rewind = PKFeature(id: "rewind", name: "Rewind", description: "Replay moments and rediscover listening highlights.", icon: "arrow.counterclockwise.circle.fill", category: "intelligence")
    static let smartShuffle = PKFeature(id: "smart_shuffle", name: "Smart Shuffle", description: "Intelligent shuffle ordering based on your listening.", icon: "shuffle", category: "playback")
    static let songToNote = PKFeature(id: "song_to_note", name: "Song to Note", description: "Turn songs into structured notes.", icon: "note.text", category: "intelligence")
    static let playerTransitions = PKFeature(id: "player_transitions", name: "Player Transitions", description: "Custom animations for the Now Playing player.", icon: "film.stack", category: "appearance")
    static let adFree = PKFeature(id: "ad_free", name: "Ad-Free Listening", description: "Remove advertising from the listening experience.", icon: "nosign", category: "playback")
    static let themesIcons = PKFeature(id: "themes_icons", name: "Additional Themes & Icons", description: "Additional app themes and app icons beyond the free set.", icon: "paintbrush.fill", category: "appearance")
    static let playerLayouts = PKFeature(id: "player_layouts", name: "Advanced Player Layouts", description: "Additional layouts for the Now Playing player.", icon: "rectangle.3.group.fill", category: "appearance")
    static let personalization = PKFeature(id: "personalization", name: "Advanced Personalization", description: "Advanced personalization controls across the app.", icon: "slider.horizontal.3", category: "personalization")
    static let cloudStorage = PKFeature(id: "cloud_storage", name: "Extended Cloud Storage", description: "Extended cloud storage for Listenify data.", icon: "externaldrive.fill.badge.icloud", category: "cloud")
    static let cloudBackups = PKFeature(id: "cloud_backups", name: "Advanced Cloud Backups", description: "Advanced cloud backup controls for Listenify data.", icon: "icloud.and.arrow.up.fill", category: "cloud")
    static let deviceSync = PKFeature(id: "device_sync", name: "Advanced Device Synchronization", description: "Advanced synchronization across Listenify devices.", icon: "arrow.triangle.2.circlepath.icloud.fill", category: "cloud")
    static let exclusiveThemesIcons = PKFeature(id: "exclusive_themes_icons", name: "Exclusive Themes & Icons", description: "Exclusive themes, icons and player transitions for Listenify One.", icon: "sparkles.rectangle.stack.fill", category: "appearance")
    static let earlyAccess = PKFeature(id: "early_access", name: "Early Access", description: "Early access to eligible Listenify features.", icon: "clock.badge.checkmark.fill", category: "general")
    static let prioritySupport = PKFeature(id: "priority_support", name: "Priority Support", description: "Priority Listenify support.", icon: "headset.fill", category: "support")

    static let registered: [PKFeature] = [
        .adFree, .themesIcons, .advancedStyleKit, .playerTransitions, .playerLayouts,
        .smartShuffle, .songToNote, .axDJ, .sing, .audioExperience, .rewind,
        .personalization, .cloudStorage, .cloudBackups, .deviceSync,
        .exclusiveThemesIcons, .earlyAccess, .prioritySupport,
    ]

    /// Existing Listenify feature flag that must also be enabled globally
    /// for the capability to be available, when one exists.
    var linkedFeatureFlag: String? {
        switch id {
        case "stylekit": return "com.Listenify.StylesConfig.isEnabled"
        case "audio_experience": return "com.Listenify.AudioExperienceService.isEnabled"
        case "ax_dj": return "com.Listenify.DJ.isEnabled"
        case "sing": return "com.Listenify.Sing.isEnabled"
        case "smart_shuffle": return "com.Listenify.SmartShuffle.isEnabled"
        case "song_to_note": return "com.Listenify.SongToNote.isEnabled"
        case "player_transitions": return "com.Listenify.PlayerTransitions.isEnabled"
        default: return nil
        }
    }
}

/// Minimal JSON value for additive, server-configured metadata.
enum PKJSONValue: Codable, Hashable, Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: PKJSONValue])
    case array([PKJSONValue])
    case null

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([String: PKJSONValue].self) { self = .object(v) }
        else if let v = try? c.decode([PKJSONValue].self) { self = .array(v) }
        else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "Unsupported JSON value") }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }
}
