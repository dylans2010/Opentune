import Foundation

// MARK: - Style categories

enum SKStyleCategory: String, Codable, Sendable, CaseIterable, Identifiable {
    case lyrics, player, theme, artwork, layout, typography, motion,
         effects, haptics, components, audioExperience

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .lyrics: return String(localized: "Lyrics")
        case .player: return String(localized: "Now Playing")
        case .theme: return String(localized: "App Themes")
        case .artwork: return String(localized: "Artwork")
        case .layout: return String(localized: "Layouts")
        case .typography: return String(localized: "Typography")
        case .motion: return String(localized: "Motion & Animations")
        case .effects: return String(localized: "Shaders & Effects")
        case .haptics: return String(localized: "Haptics")
        case .components: return String(localized: "Components")
        case .audioExperience: return String(localized: "Audio Experience")
        }
    }

    var systemImage: String {
        switch self {
        case .lyrics: return "text.quote"
        case .player: return "play.rectangle"
        case .theme: return "paintpalette"
        case .artwork: return "photo.artframe"
        case .layout: return "rectangle.3.group"
        case .typography: return "textformat"
        case .motion: return "wand.and.sparkles"
        case .effects: return "sparkles"
        case .haptics: return "waveform"
        case .components: return "switch.2"
        case .audioExperience: return "waveform.and.mic"
        }
    }
}

// MARK: - Style profile

/// A complete, versioned style. Every category is present so a profile can be
/// applied wholesale or mined category-by-category.
struct SKStyleProfile: Codable, Hashable, Sendable, Identifiable {
    static let currentSchemaVersion = 1

    var id: String = UUID().uuidString
    var schemaVersion: Int = SKStyleProfile.currentSchemaVersion
    var name: String
    var author: String = ""
    var styleDescription: String = ""
    var createdAt: Date = Date()
    var modifiedAt: Date = Date()
    var isBuiltIn = false
    var isFavorite = false
    var isArchived = false
    var lastUsedAt: Date?

    var lyrics = SKLyricsStyle()
    var player = SKPlayerStyle()
    var theme = SKThemeStyle()
    var artwork = SKArtworkStyle()
    var layout = SKLayoutStyle()
    var typography = SKTypographyStyle()
    var motion = SKMotionStyle()
    var effects = SKEffectsStyle()
    var haptics = SKHapticsStyle()
    var components = SKComponentStyle()
    var audioExperience = SKAudioExperienceStyle()

    init(name: String) {
        self.name = name
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? String(localized: "Style")
        author = try c.decodeIfPresent(String.self, forKey: .author) ?? ""
        styleDescription = try c.decodeIfPresent(String.self, forKey: .styleDescription) ?? ""
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        modifiedAt = try c.decodeIfPresent(Date.self, forKey: .modifiedAt) ?? Date()
        isBuiltIn = try c.decodeIfPresent(Bool.self, forKey: .isBuiltIn) ?? false
        isFavorite = try c.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        isArchived = try c.decodeIfPresent(Bool.self, forKey: .isArchived) ?? false
        lastUsedAt = try c.decodeIfPresent(Date.self, forKey: .lastUsedAt)
        lyrics = try c.decodeIfPresent(SKLyricsStyle.self, forKey: .lyrics) ?? SKLyricsStyle()
        player = try c.decodeIfPresent(SKPlayerStyle.self, forKey: .player) ?? SKPlayerStyle()
        theme = try c.decodeIfPresent(SKThemeStyle.self, forKey: .theme) ?? SKThemeStyle()
        artwork = try c.decodeIfPresent(SKArtworkStyle.self, forKey: .artwork) ?? SKArtworkStyle()
        layout = try c.decodeIfPresent(SKLayoutStyle.self, forKey: .layout) ?? SKLayoutStyle()
        typography = try c.decodeIfPresent(SKTypographyStyle.self, forKey: .typography) ?? SKTypographyStyle()
        motion = try c.decodeIfPresent(SKMotionStyle.self, forKey: .motion) ?? SKMotionStyle()
        effects = try c.decodeIfPresent(SKEffectsStyle.self, forKey: .effects) ?? SKEffectsStyle()
        haptics = try c.decodeIfPresent(SKHapticsStyle.self, forKey: .haptics) ?? SKHapticsStyle()
        components = try c.decodeIfPresent(SKComponentStyle.self, forKey: .components) ?? SKComponentStyle()
        audioExperience = try c.decodeIfPresent(SKAudioExperienceStyle.self, forKey: .audioExperience) ?? SKAudioExperienceStyle()
    }

    func touches(_ category: SKStyleCategory) -> Bool {
        // All categories are always present in a profile; a "category profile"
        // is expressed through selection masks, not missing fields.
        true
    }
}

// MARK: - Resolved style (what views actually consume)

/// The deterministic result of: active profile + per-category overrides +
/// adaptive resolution + accessibility floor. Rebuilt by `SKStyleResolver`.
struct SKResolvedStyle: Hashable, Sendable {
    var lyrics = SKLyricsStyle()
    var player = SKPlayerStyle()
    var theme = SKThemeStyle()
    var artwork = SKArtworkStyle()
    var layout = SKLayoutStyle()
    var typography = SKTypographyStyle()
    var motion = SKMotionStyle()
    var effects = SKEffectsStyle()
    var haptics = SKHapticsStyle()
    var components = SKComponentStyle()
    var audioExperience = SKAudioExperienceStyle()
    var sourceProfileID: String?
    var sourceProfileName: String = ""
    /// Categories whose values come from a different profile than the source.
    var categorySources: [SKStyleCategory: String] = [:]

    func categoryValue(_ category: SKStyleCategory) -> Any {
        switch category {
        case .lyrics: return lyrics
        case .player: return player
        case .theme: return theme
        case .artwork: return artwork
        case .layout: return layout
        case .typography: return typography
        case .motion: return motion
        case .effects: return effects
        case .haptics: return haptics
        case .components: return components
        case .audioExperience: return audioExperience
        }
    }
}

// MARK: - Category overrides

/// Lets a user mix e.g. lyrics from one profile and a player layout from
/// another. Maps a category to the profile id supplying it.
struct SKCategoryOverrides: Codable, Hashable, Sendable {
    var sources: [SKStyleCategory: String] = [:]

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sources = try c.decodeIfPresent([SKStyleCategory: String].self, forKey: .sources) ?? [:]
    }
}

// MARK: - Per-content bindings (per-song/artist/album/playlist styles)

enum SKBindingScope: String, Codable, Sendable, CaseIterable, Identifiable {
    case song, artist, album, playlist

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .song: return String(localized: "Song")
        case .artist: return String(localized: "Artist")
        case .album: return String(localized: "Album")
        case .playlist: return String(localized: "Playlist")
        }
    }
}

/// Associates a content identifier with a profile id for a category.
struct SKStyleBindings: Codable, Hashable, Sendable {
    /// Key format: "<scope>:<category>:<contentID>" -> profile id
    var map: [String: String] = [:]

    init() {}

    static func key(scope: SKBindingScope, category: SKStyleCategory, contentID: String) -> String {
        "\(scope.rawValue):\(category.rawValue):\(contentID)"
    }

    func profileID(scope: SKBindingScope, category: SKStyleCategory, contentID: String) -> String? {
        map[Self.key(scope: scope, category: category, contentID: contentID)]
    }

    mutating func bind(scope: SKBindingScope, category: SKStyleCategory, contentID: String, profileID: String?) {
        map[Self.key(scope: scope, category: category, contentID: contentID)] = profileID
    }
}
