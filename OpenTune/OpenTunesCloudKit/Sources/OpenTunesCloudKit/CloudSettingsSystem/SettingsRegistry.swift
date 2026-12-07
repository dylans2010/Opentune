import Foundation

/// A settings value in a schema-neutral form.
public enum SettingValue: Codable, Hashable, Sendable {
    case string(String)
    case bool(Bool)
    case int(Int)
    case double(Double)
    case json(Data)

    private enum CodingKeys: String, CodingKey { case type, value }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .type) {
        case "string": self = .string(try c.decode(String.self, forKey: .value))
        case "bool": self = .bool(try c.decode(Bool.self, forKey: .value))
        case "int": self = .int(try c.decode(Int.self, forKey: .value))
        case "double": self = .double(try c.decode(Double.self, forKey: .value))
        case "json": self = .json(try c.decode(Data.self, forKey: .value))
        default: throw CloudError.decoding("Unknown settings value type.")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .string(let value): try c.encode("string", forKey: .type); try c.encode(value, forKey: .value)
        case .bool(let value): try c.encode("bool", forKey: .type); try c.encode(value, forKey: .value)
        case .int(let value): try c.encode("int", forKey: .type); try c.encode(value, forKey: .value)
        case .double(let value): try c.encode("double", forKey: .type); try c.encode(value, forKey: .value)
        case .json(let value): try c.encode("json", forKey: .type); try c.encode(value, forKey: .value)
        }
    }

    public var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    public var boolValue: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    public var intValue: Int? {
        if case .int(let value) = self { return value }
        return nil
    }

    public var doubleValue: Double? {
        if case .double(let value) = self { return value }
        return nil
    }
}

/// Where a setting belongs.
public enum SettingScope: String, Codable, Sendable {
    /// Follows the account everywhere.
    case account
    /// Belongs to one installation only and is never uploaded.
    case device
}

/// How a setting participates in synchronization.
public enum SettingSyncPolicy: String, Codable, Sendable {
    /// Core preference: synchronized by default.
    case required
    /// Sensitive or optional: synchronized only when the user opted in.
    case optional
    /// Never synchronized.
    case localOnly
}

public enum SettingValueType: String, Codable, Sendable {
    case string, bool, int, double, json
}

public enum SettingValidation: Sendable, Hashable {
    case none
    case nonEmptyString
    case oneOf([String])
    case closedRange(ClosedRange<Double>)

    public func validate(_ value: SettingValue) -> Bool {
        switch (self, value) {
        case (.none, _):
            return true
        case (.nonEmptyString, .string(let text)):
            return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case (.oneOf(let allowed), .string(let text)):
            return allowed.contains(text)
        case (.closedRange(let range), .double(let number)):
            return range.contains(number)
        case (.closedRange(let range), .int(let number)):
            return range.contains(Double(number))
        default:
            return false
        }
    }
}

/// Static description of one setting. New account-level settings must be
/// registered here so they join synchronization automatically.
public struct SettingDescriptor: Hashable, Sendable, Identifiable {
    public var id: String { key }
    public var key: String
    public var type: SettingValueType
    public var defaultValue: SettingValue?
    public var scope: SettingScope
    public var syncPolicy: SettingSyncPolicy
    public var schemaVersion: Int
    public var validation: SettingValidation
    public var platforms: Set<DeviceMetadata.Platform>?
    /// The cloud key is stable; a platform may already store the same
    /// preference under a different local `UserDefaults` key.
    public var storageKeyOverrides: [DeviceMetadata.Platform: String]

    public init(
        key: String,
        type: SettingValueType,
        defaultValue: SettingValue? = nil,
        scope: SettingScope = .account,
        syncPolicy: SettingSyncPolicy = .required,
        schemaVersion: Int = 1,
        validation: SettingValidation = .none,
        platforms: Set<DeviceMetadata.Platform>? = nil,
        storageKeyOverrides: [DeviceMetadata.Platform: String] = [:]
    ) {
        self.key = key
        self.type = type
        self.defaultValue = defaultValue
        self.scope = scope
        self.syncPolicy = syncPolicy
        self.schemaVersion = schemaVersion
        self.validation = validation
        self.platforms = platforms
        self.storageKeyOverrides = storageKeyOverrides
    }

    public var isSynchronizable: Bool {
        scope == .account && syncPolicy != .localOnly
    }

    public func storageKey(for platform: DeviceMetadata.Platform) -> String {
        storageKeyOverrides[platform] ?? key
    }
}

/// The central registry of OpenTunes settings.
///
/// The catalog mirrors the keys the app already persists in `UserDefaults`
/// (see `BackupSettingsCollector`) plus the cloud-only preferences introduced
/// for synchronization. Hardware-specific values are registered as `.device`
/// so they are never uploaded.
public struct SettingsRegistry: Sendable {
    public private(set) var descriptors: [String: SettingDescriptor]

    public init(descriptors: [SettingDescriptor] = SettingsRegistry.catalog) {
        self.descriptors = Dictionary(uniqueKeysWithValues: descriptors.map { ($0.key, $0) })
    }

    public mutating func register(_ descriptor: SettingDescriptor) {
        descriptors[descriptor.key] = descriptor
    }

    public func descriptor(for key: String) -> SettingDescriptor? {
        descriptors[key]
    }

    public func value(of key: String, in values: [String: SettingValue]) -> SettingValue? {
        values[key]
    }

    /// Keys that may be sent to the cloud for `platform`.
    public func synchronizableKeys(for platform: DeviceMetadata.Platform) -> [String] {
        descriptors.values
            .filter { $0.isSynchronizable }
            .filter { $0.platforms == nil || $0.platforms?.contains(platform) == true }
            .map(\.key)
            .sorted()
    }

    // MARK: - Catalog

    /// The complete, explicit settings inventory. File-backed stores (audio
    /// profiles, transitions, DJ voice profiles, section repeat documents) are
    /// uploaded as typed payloads by their own sync adapters rather than as
    /// scalar values; their owning preferences are listed here.
    public static let catalog: [SettingDescriptor] = [
        // General
        SettingDescriptor(key: "general.language", type: .string),
        SettingDescriptor(key: "general.region", type: .string),
        SettingDescriptor(key: "general.startupTab", type: .string),
        SettingDescriptor(key: "general.restoreSession", type: .bool, defaultValue: .bool(true)),
        SettingDescriptor(key: "cloud.sync.enabled", type: .bool, defaultValue: .bool(true)),
        SettingDescriptor(key: "cloud.sync.intelligenceEnabled", type: .bool, defaultValue: .bool(true), syncPolicy: .optional),
        SettingDescriptor(key: "cloud.sync.listeningHistoryEnabled", type: .bool, defaultValue: .bool(true), syncPolicy: .optional),

        // Appearance
        SettingDescriptor(key: "appearance.colorScheme", type: .string, validation: .oneOf(["system", "light", "dark", "amoled"])),
        SettingDescriptor(key: "appearance.artworkColors", type: .bool, defaultValue: .bool(true)),
        SettingDescriptor(key: "appearance.font", type: .string),
        SettingDescriptor(key: "appearance.weight", type: .string),
        // The iOS app stores the accent as `appearance.accentPreset`; macOS as
        // `appearance.accent`. The cloud key is shared.
        SettingDescriptor(
            key: "appearance.accentPreset",
            type: .string,
            storageKeyOverrides: [.macOS: "appearance.accent"]
        ),
        SettingDescriptor(key: "appearance.motionArtwork", type: .string),

        // Library
        SettingDescriptor(key: "library.layoutGrid", type: .bool, defaultValue: .bool(false)),
        SettingDescriptor(key: "library.tab", type: .string),
        SettingDescriptor(key: "library.sortField", type: .string),
        SettingDescriptor(key: "library.sortAscending", type: .bool, defaultValue: .bool(true)),
        SettingDescriptor(key: "discovery.personalizationEnabled", type: .bool, defaultValue: .bool(true)),

        // Playback
        SettingDescriptor(key: "player.background", type: .string),
        SettingDescriptor(key: "player.defaultSleepMinutes", type: .int, validation: .closedRange(0...1440)),
        SettingDescriptor(key: "player.repeat", type: .string),
        SettingDescriptor(key: "player.shuffleMode", type: .string),
        SettingDescriptor(key: "player.speed", type: .double, defaultValue: .double(1), validation: .closedRange(0.25...4.0)),
        SettingDescriptor(key: "player.keepPitch", type: .bool, defaultValue: .bool(true)),
        SettingDescriptor(key: "player.autoplay", type: .bool, defaultValue: .bool(true)),
        SettingDescriptor(key: "player.sleepFadeSeconds", type: .int, defaultValue: .int(8), validation: .closedRange(0...60)),
        SettingDescriptor(key: "player.wifiOnlyQuality", type: .string),
        SettingDescriptor(key: "player.cellularQuality", type: .string),
        SettingDescriptor(key: "player.effectsBypassed", type: .bool, defaultValue: .bool(false)),
        SettingDescriptor(key: "player.shuffleIncludeRecommendations", type: .bool, defaultValue: .bool(false)),
        SettingDescriptor(key: "smartShuffle.preferences", type: .string),
        SettingDescriptor(key: "smartShuffle.state", type: .string),
        // Hardware-attached stream output: device scope, never uploaded.
        SettingDescriptor(key: "audio.outputDeviceID", type: .string, scope: .device, syncPolicy: .localOnly),

        // Audio Experience / Transition Studio / Equalizer
        SettingDescriptor(key: "player.audioEffects", type: .json),
        SettingDescriptor(key: "player.transitionProfile", type: .json),
        SettingDescriptor(key: "player.loudness", type: .json),
        SettingDescriptor(key: "audio.experience.enabled", type: .bool, defaultValue: .bool(true)),
        SettingDescriptor(key: "audio.equalizer.preset", type: .string),
        SettingDescriptor(key: "audio.transition.crossfadeSeconds", type: .double, validation: .closedRange(0...20)),
        SettingDescriptor(key: "audio.intelligentVolume.enabled", type: .bool, defaultValue: .bool(false)),

        // Lyrics
        SettingDescriptor(key: "lyrics.fontSize", type: .string),
        SettingDescriptor(key: "player.lyricsPreview", type: .bool, defaultValue: .bool(false)),
        SettingDescriptor(key: "lyrics.translation.automatic", type: .bool, defaultValue: .bool(false)),
        SettingDescriptor(key: "lyrics.translation.mode", type: .string),
        SettingDescriptor(key: "lyrics.translation.targetLanguage", type: .string),
        SettingDescriptor(key: "lyrics.translation.engine", type: .string),

        // Downloads
        SettingDescriptor(key: "downloads.wifiOnly", type: .bool, defaultValue: .bool(true)),
        SettingDescriptor(key: "downloads.preferredQuality", type: .string),
        SettingDescriptor(key: "downloads.intelligent.enabled", type: .bool, defaultValue: .bool(false)),

        // Haptics
        SettingDescriptor(key: "appearance.hapticsEnabled", type: .bool, defaultValue: .bool(true)),
        SettingDescriptor(key: "haptics.audioReactive.enabled", type: .bool, defaultValue: .bool(false)),
        SettingDescriptor(key: "haptics.audioReactive.streamedSongs", type: .bool, defaultValue: .bool(false)),
        SettingDescriptor(key: "haptics.audioReactive.strength", type: .string),

        // Privacy
        SettingDescriptor(key: "privacy.recordHistory", type: .bool, defaultValue: .bool(true)),
        SettingDescriptor(key: "privacy.shareListeningStatus", type: .bool, defaultValue: .bool(true), syncPolicy: .optional),
        SettingDescriptor(key: "privacy.socialEnabled", type: .bool, defaultValue: .bool(true), syncPolicy: .optional),

        // DJ
        SettingDescriptor(key: "dj.explanations", type: .bool, defaultValue: .bool(true)),
        SettingDescriptor(key: "djvoice.enabled", type: .bool, defaultValue: .bool(true)),
        SettingDescriptor(key: "djvoice.automaticFallback", type: .bool, defaultValue: .bool(true)),
        SettingDescriptor(key: "djvoice.useVoiceModel", type: .bool, defaultValue: .bool(false)),
        SettingDescriptor(key: "djvoice.preferredVoiceID", type: .string),
        SettingDescriptor(key: "djvoice.speechRate", type: .double, defaultValue: .double(0.5), validation: .closedRange(0...1)),
        SettingDescriptor(key: "djvoice.volume", type: .double, defaultValue: .double(0.8), validation: .closedRange(0...1)),
        SettingDescriptor(key: "dj.announcementFrequency", type: .string),

        // Sing
        SettingDescriptor(key: "sing.vocalLevel", type: .double, defaultValue: .double(0.5), validation: .closedRange(0...1)),

        // Radio
        SettingDescriptor(key: "radio.preferredGenre", type: .string),
        SettingDescriptor(key: "radio.explicitAllowed", type: .bool, defaultValue: .bool(false), syncPolicy: .optional),

        // Search / content
        SettingDescriptor(key: "search.historyEnabled", type: .bool, defaultValue: .bool(true), syncPolicy: .optional),
        SettingDescriptor(key: "content.explicitAllowed", type: .bool, defaultValue: .bool(false)),

        // OpenShare
        SettingDescriptor(
            key: "openShare.backgroundSyncEnabled",
            type: .bool,
            defaultValue: .bool(false),
            syncPolicy: .optional,
            storageKeyOverrides: [.iOS: "openShare.backgroundSyncEnabled"]
        ),

        // Widget / hardware-only state
        SettingDescriptor(key: "widget.snapshot", type: .json, scope: .device, syncPolicy: .localOnly),
        SettingDescriptor(key: "audio.profileRouteAssignments", type: .json, scope: .device, syncPolicy: .localOnly),
    ]
}
