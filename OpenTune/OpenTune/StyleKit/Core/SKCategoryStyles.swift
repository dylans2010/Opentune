import SwiftUI

// MARK: - Now Playing (player) style

enum SKPlayerLayoutPreset: String, Codable, Sendable, CaseIterable, Identifiable {
    case `default`, classic, compact, immersive, cinematic, minimal,
         artworkFocus, lyricsFocus, vinyl, retro, glass, landscape,
         splitView, fullBleed, studio

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .default: return String(localized: "Default")
        case .classic: return String(localized: "Classic")
        case .compact: return String(localized: "Compact")
        case .immersive: return String(localized: "Immersive")
        case .cinematic: return String(localized: "Cinematic")
        case .minimal: return String(localized: "Minimal")
        case .artworkFocus: return String(localized: "Artwork Focus")
        case .lyricsFocus: return String(localized: "Lyrics Focus")
        case .vinyl: return String(localized: "Vinyl")
        case .retro: return String(localized: "Retro")
        case .glass: return String(localized: "Glass")
        case .landscape: return String(localized: "Landscape")
        case .splitView: return String(localized: "Split View")
        case .fullBleed: return String(localized: "Full Bleed")
        case .studio: return String(localized: "Studio")
        }
    }
}

enum SKArtworkAspect: String, Codable, Sendable, CaseIterable, Identifiable {
    case square, wide, tall

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .square: return String(localized: "Square")
        case .wide: return String(localized: "Wide")
        case .tall: return String(localized: "Tall")
        }
    }

    var ratio: CGFloat {
        switch self {
        case .square: return 1.0
        case .wide: return 1.5
        case .tall: return 0.78
        }
    }
}

enum SKControlButtonStyle: String, Codable, Sendable, CaseIterable, Identifiable {
    case plain, glass, solid

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .plain: return String(localized: "Plain")
        case .glass: return String(localized: "Glass")
        case .solid: return String(localized: "Solid")
        }
    }
}

enum SKProgressStyle: String, Codable, Sendable, CaseIterable, Identifiable {
    case line, capsule, waveform

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .line: return String(localized: "Line")
        case .capsule: return String(localized: "Capsule")
        case .waveform: return String(localized: "Waveform")
        }
    }
}

enum SKTimeFormat: String, Codable, Sendable, CaseIterable, Identifiable {
    case elapsedRemaining, elapsed, duration

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .elapsedRemaining: return String(localized: "Elapsed + Remaining")
        case .elapsed: return String(localized: "Elapsed")
        case .duration: return String(localized: "Duration")
        }
    }
}

struct SKPlayerArtworkConfig: Codable, Hashable, Sendable {
    var sizeScale: Double = 1.0
    var cornerRadius: Double?            // nil = system radius
    var aspect: SKArtworkAspect = .square
    var pausedScale: Double = 0.94
    var playingScale: Double = 1.0
    var shadow = SKShadowSpec(enabled: true, radius: 18, y: 10, opacity: 0.35)
    var reflection = false
    var border = SKBorderSpec()
    var rotation = false                 // vinyl rotation while playing
    var vinyl = false
    var animatedArtwork = true
    var transitionDuration: Double = 0.45

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sizeScale = try c.decodeIfPresent(Double.self, forKey: .sizeScale) ?? 1.0
        cornerRadius = try c.decodeIfPresent(Double.self, forKey: .cornerRadius)
        aspect = try c.decodeIfPresent(SKArtworkAspect.self, forKey: .aspect) ?? .square
        pausedScale = try c.decodeIfPresent(Double.self, forKey: .pausedScale) ?? 0.94
        playingScale = try c.decodeIfPresent(Double.self, forKey: .playingScale) ?? 1.0
        shadow = try c.decodeIfPresent(SKShadowSpec.self, forKey: .shadow) ?? SKShadowSpec(enabled: true, radius: 18, y: 10, opacity: 0.35)
        reflection = try c.decodeIfPresent(Bool.self, forKey: .reflection) ?? false
        border = try c.decodeIfPresent(SKBorderSpec.self, forKey: .border) ?? SKBorderSpec()
        rotation = try c.decodeIfPresent(Bool.self, forKey: .rotation) ?? false
        vinyl = try c.decodeIfPresent(Bool.self, forKey: .vinyl) ?? false
        animatedArtwork = try c.decodeIfPresent(Bool.self, forKey: .animatedArtwork) ?? true
        transitionDuration = try c.decodeIfPresent(Double.self, forKey: .transitionDuration) ?? 0.45
    }
}

struct SKPlayerControlsConfig: Codable, Hashable, Sendable {
    var sizeScale: Double = 1.0
    var spacingScale: Double = 1.0
    var alignment: SKHorizontalAlignment = .center
    var symbolWeight: SKFontWeight = .semibold
    var buttonStyle: SKControlButtonStyle = .plain
    var progressStyle: SKProgressStyle = .line
    var sliderThickness: Double = 1.0
    var timeFormat: SKTimeFormat = .elapsedRemaining
    var showVolumeSlider = true
    var showDJChip = true
    var showLikeButton = true
    var showLyricsButton = true
    var showQueueButton = true
    var showOutputButton = true
    var showHeaderSource = true

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sizeScale = try c.decodeIfPresent(Double.self, forKey: .sizeScale) ?? 1.0
        spacingScale = try c.decodeIfPresent(Double.self, forKey: .spacingScale) ?? 1.0
        alignment = try c.decodeIfPresent(SKHorizontalAlignment.self, forKey: .alignment) ?? .center
        symbolWeight = try c.decodeIfPresent(SKFontWeight.self, forKey: .symbolWeight) ?? .semibold
        buttonStyle = try c.decodeIfPresent(SKControlButtonStyle.self, forKey: .buttonStyle) ?? .plain
        progressStyle = try c.decodeIfPresent(SKProgressStyle.self, forKey: .progressStyle) ?? .line
        sliderThickness = try c.decodeIfPresent(Double.self, forKey: .sliderThickness) ?? 1.0
        timeFormat = try c.decodeIfPresent(SKTimeFormat.self, forKey: .timeFormat) ?? .elapsedRemaining
        showVolumeSlider = try c.decodeIfPresent(Bool.self, forKey: .showVolumeSlider) ?? true
        showDJChip = try c.decodeIfPresent(Bool.self, forKey: .showDJChip) ?? true
        showLikeButton = try c.decodeIfPresent(Bool.self, forKey: .showLikeButton) ?? true
        showLyricsButton = try c.decodeIfPresent(Bool.self, forKey: .showLyricsButton) ?? true
        showQueueButton = try c.decodeIfPresent(Bool.self, forKey: .showQueueButton) ?? true
        showOutputButton = try c.decodeIfPresent(Bool.self, forKey: .showOutputButton) ?? true
        showHeaderSource = try c.decodeIfPresent(Bool.self, forKey: .showHeaderSource) ?? true
    }
}

struct SKPlayerStyle: Codable, Hashable, Sendable {
    var layout: SKPlayerLayoutPreset = .default
    var artwork = SKPlayerArtworkConfig()
    var controls = SKPlayerControlsConfig()

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        layout = try c.decodeIfPresent(SKPlayerLayoutPreset.self, forKey: .layout) ?? .default
        artwork = try c.decodeIfPresent(SKPlayerArtworkConfig.self, forKey: .artwork) ?? SKPlayerArtworkConfig()
        controls = try c.decodeIfPresent(SKPlayerControlsConfig.self, forKey: .controls) ?? SKPlayerControlsConfig()
    }
}

// MARK: - Theme style

enum SKThemePreset: String, Codable, Sendable, CaseIterable, Identifiable {
    case system, light, dark, amoled, midnight, liquid, aurora, ocean,
         forest, sunset, monochrome, retro, cinematic, minimal, adaptive

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .system: return String(localized: "System")
        case .light: return String(localized: "Light")
        case .dark: return String(localized: "Dark")
        case .amoled: return String(localized: "AMOLED")
        case .midnight: return String(localized: "Midnight")
        case .liquid: return String(localized: "Liquid")
        case .aurora: return String(localized: "Aurora")
        case .ocean: return String(localized: "Ocean")
        case .forest: return String(localized: "Forest")
        case .sunset: return String(localized: "Sunset")
        case .monochrome: return String(localized: "Monochrome")
        case .retro: return String(localized: "Retro")
        case .cinematic: return String(localized: "Cinematic")
        case .minimal: return String(localized: "Minimal")
        case .adaptive: return String(localized: "Adaptive")
        }
    }
}

/// Semantic design tokens. `nil` fields inherit the platform default.
struct SKThemeTokens: Codable, Hashable, Sendable {
    var accentHex: String?                  // custom accent; nil = keep preset
    var accentPreset: String?               // AppTheme.AccentPreset rawValue
    var secondaryAccentHex: String?
    var backgroundHex: String?
    var groupedBackgroundHex: String?
    var surfaceHex: String?
    var primaryTextHex: String?
    var secondaryTextHex: String?
    var separatorHex: String?
    var selectionHex: String?
    var highlightHex: String?
    var cornerRadiusScale: Double = 1.0
    var materialIntensity: Double = 1.0
    var transparency: Double = 1.0
    var shadowIntensity: Double = 1.0
    var gradientBackground = false
    var gradientStartHex: String = "#000000"
    var gradientEndHex: String = "#1A1A2E"
    var artworkDerived = false

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        accentHex = try c.decodeIfPresent(String.self, forKey: .accentHex)
        accentPreset = try c.decodeIfPresent(String.self, forKey: .accentPreset)
        secondaryAccentHex = try c.decodeIfPresent(String.self, forKey: .secondaryAccentHex)
        backgroundHex = try c.decodeIfPresent(String.self, forKey: .backgroundHex)
        groupedBackgroundHex = try c.decodeIfPresent(String.self, forKey: .groupedBackgroundHex)
        surfaceHex = try c.decodeIfPresent(String.self, forKey: .surfaceHex)
        primaryTextHex = try c.decodeIfPresent(String.self, forKey: .primaryTextHex)
        secondaryTextHex = try c.decodeIfPresent(String.self, forKey: .secondaryTextHex)
        separatorHex = try c.decodeIfPresent(String.self, forKey: .separatorHex)
        selectionHex = try c.decodeIfPresent(String.self, forKey: .selectionHex)
        highlightHex = try c.decodeIfPresent(String.self, forKey: .highlightHex)
        cornerRadiusScale = try c.decodeIfPresent(Double.self, forKey: .cornerRadiusScale) ?? 1.0
        materialIntensity = try c.decodeIfPresent(Double.self, forKey: .materialIntensity) ?? 1.0
        transparency = try c.decodeIfPresent(Double.self, forKey: .transparency) ?? 1.0
        shadowIntensity = try c.decodeIfPresent(Double.self, forKey: .shadowIntensity) ?? 1.0
        gradientBackground = try c.decodeIfPresent(Bool.self, forKey: .gradientBackground) ?? false
        gradientStartHex = try c.decodeIfPresent(String.self, forKey: .gradientStartHex) ?? "#000000"
        gradientEndHex = try c.decodeIfPresent(String.self, forKey: .gradientEndHex) ?? "#1A1A2E"
        artworkDerived = try c.decodeIfPresent(Bool.self, forKey: .artworkDerived) ?? false
    }
}

struct SKThemeStyle: Codable, Hashable, Sendable {
    var preset: SKThemePreset = .system
    var darkMode: AppearanceStore.ThemeMode = .system
    var tokens = SKThemeTokens()
    /// Independent dark-mode token overrides; nil values fall back to `tokens`.
    var darkTokens = SKThemeTokens()
    var autoSwitch = false   // follow sunrise/sunset via system appearance

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        preset = try c.decodeIfPresent(SKThemePreset.self, forKey: .preset) ?? .system
        darkMode = try c.decodeIfPresent(AppearanceStore.ThemeMode.self, forKey: .darkMode) ?? .system
        tokens = try c.decodeIfPresent(SKThemeTokens.self, forKey: .tokens) ?? SKThemeTokens()
        darkTokens = try c.decodeIfPresent(SKThemeTokens.self, forKey: .darkTokens) ?? SKThemeTokens()
        autoSwitch = try c.decodeIfPresent(Bool.self, forKey: .autoSwitch) ?? false
    }

    func tokens(for scheme: SKColorScheme) -> SKThemeTokens {
        scheme == .dark ? darkTokens.merged(over: tokens) : tokens
    }
}

enum SKColorScheme: String, Codable, Sendable {
    case light, dark
}

extension SKThemeTokens {
    func merged(over base: SKThemeTokens) -> SKThemeTokens {
        var result = base
        if accentHex != nil { result.accentHex = accentHex }
        if accentPreset != nil { result.accentPreset = accentPreset }
        if secondaryAccentHex != nil { result.secondaryAccentHex = secondaryAccentHex }
        if backgroundHex != nil { result.backgroundHex = backgroundHex }
        if groupedBackgroundHex != nil { result.groupedBackgroundHex = groupedBackgroundHex }
        if surfaceHex != nil { result.surfaceHex = surfaceHex }
        if primaryTextHex != nil { result.primaryTextHex = primaryTextHex }
        if secondaryTextHex != nil { result.secondaryTextHex = secondaryTextHex }
        if separatorHex != nil { result.separatorHex = separatorHex }
        if selectionHex != nil { result.selectionHex = selectionHex }
        if highlightHex != nil { result.highlightHex = highlightHex }
        result.cornerRadiusScale = cornerRadiusScale
        result.materialIntensity = materialIntensity
        result.transparency = transparency
        result.shadowIntensity = shadowIntensity
        result.gradientBackground = gradientBackground
        result.gradientStartHex = gradientStartHex
        result.gradientEndHex = gradientEndHex
        result.artworkDerived = artworkDerived
        return result
    }
}

// MARK: - Artwork style

enum SKArtworkPresentation: String, Codable, Sendable, CaseIterable, Identifiable {
    case `static`, animated, fullscreen, blurred, mesh

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .static: return String(localized: "Static")
        case .animated: return String(localized: "Animated")
        case .fullscreen: return String(localized: "Full Screen")
        case .blurred: return String(localized: "Blurred")
        case .mesh: return String(localized: "Mesh Gradient")
        }
    }
}

enum SKArtworkTransitionStyle: String, Codable, Sendable, CaseIterable, Identifiable {
    case crossfade, slide, zoom, fade

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .crossfade: return String(localized: "Crossfade")
        case .slide: return String(localized: "Slide")
        case .zoom: return String(localized: "Zoom")
        case .fade: return String(localized: "Fade")
        }
    }
}

struct SKArtworkStyle: Codable, Hashable, Sendable {
    var presentation: SKArtworkPresentation = .blurred
    var saturation: Double = 1.0
    var brightness: Double = 0.0          // -1…1 offset
    var contrast: Double = 1.0
    var exposure: Double = 0.0            // -1…1
    var vibrance: Double = 0.0            // -1…1
    var blurRadius: Double = 30
    var backgroundDimming: Double = 0.5   // 0…1 extra dim on the wash
    var gradientOverlay = false
    var gradientTopHex: String = "#000000"
    var gradientBottomHex: String = "#000000"
    var vignette = SKEffectParams()
    var grain = SKEffectParams()
    var border = SKBorderSpec()
    var reflections = false
    var dynamicShadows = true
    var parallax = SKEffectParams()
    var motionEffects = SKEffectParams()
    var transition: SKArtworkTransitionStyle = .crossfade
    var adaptiveContrast = true
    var customBackgroundHex: String?      // overrides the artwork wash
    var customBackgroundHex2: String?

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        presentation = try c.decodeIfPresent(SKArtworkPresentation.self, forKey: .presentation) ?? .blurred
        saturation = try c.decodeIfPresent(Double.self, forKey: .saturation) ?? 1.0
        brightness = try c.decodeIfPresent(Double.self, forKey: .brightness) ?? 0.0
        contrast = try c.decodeIfPresent(Double.self, forKey: .contrast) ?? 1.0
        exposure = try c.decodeIfPresent(Double.self, forKey: .exposure) ?? 0.0
        vibrance = try c.decodeIfPresent(Double.self, forKey: .vibrance) ?? 0.0
        blurRadius = try c.decodeIfPresent(Double.self, forKey: .blurRadius) ?? 30
        backgroundDimming = try c.decodeIfPresent(Double.self, forKey: .backgroundDimming) ?? 0.5
        gradientOverlay = try c.decodeIfPresent(Bool.self, forKey: .gradientOverlay) ?? false
        gradientTopHex = try c.decodeIfPresent(String.self, forKey: .gradientTopHex) ?? "#000000"
        gradientBottomHex = try c.decodeIfPresent(String.self, forKey: .gradientBottomHex) ?? "#000000"
        vignette = try c.decodeIfPresent(SKEffectParams.self, forKey: .vignette) ?? SKEffectParams()
        grain = try c.decodeIfPresent(SKEffectParams.self, forKey: .grain) ?? SKEffectParams()
        border = try c.decodeIfPresent(SKBorderSpec.self, forKey: .border) ?? SKBorderSpec()
        reflections = try c.decodeIfPresent(Bool.self, forKey: .reflections) ?? false
        dynamicShadows = try c.decodeIfPresent(Bool.self, forKey: .dynamicShadows) ?? true
        parallax = try c.decodeIfPresent(SKEffectParams.self, forKey: .parallax) ?? SKEffectParams()
        motionEffects = try c.decodeIfPresent(SKEffectParams.self, forKey: .motionEffects) ?? SKEffectParams()
        transition = try c.decodeIfPresent(SKArtworkTransitionStyle.self, forKey: .transition) ?? .crossfade
        adaptiveContrast = try c.decodeIfPresent(Bool.self, forKey: .adaptiveContrast) ?? true
        customBackgroundHex = try c.decodeIfPresent(String.self, forKey: .customBackgroundHex)
        customBackgroundHex2 = try c.decodeIfPresent(String.self, forKey: .customBackgroundHex2)
    }
}

// MARK: - Layout style

enum SKHomeSection: String, Codable, Sendable, CaseIterable, Identifiable {
    case quickPicks, recentlyPlayed, topTracks, recommended, shelves, mixes

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .quickPicks: return String(localized: "Quick Picks")
        case .recentlyPlayed: return String(localized: "Recently Played")
        case .topTracks: return String(localized: "Top Tracks")
        case .recommended: return String(localized: "Recommended For You")
        case .shelves: return String(localized: "For You Shelves")
        case .mixes: return String(localized: "Your Mixes")
        }
    }
}

enum SKLibraryPresentation: String, Codable, Sendable, CaseIterable, Identifiable {
    case list, grid

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .list: return String(localized: "List")
        case .grid: return String(localized: "Grid")
        }
    }
}

enum SKCardSize: String, Codable, Sendable, CaseIterable, Identifiable {
    case small, standard, large

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .small: return String(localized: "Small")
        case .standard: return String(localized: "Standard")
        case .large: return String(localized: "Large")
        }
    }
}

struct SKLayoutStyle: Codable, Hashable, Sendable {
    var homeSectionOrder: [SKHomeSection] = SKHomeSection.allCases
    var hiddenHomeSections: [SKHomeSection] = []
    var homeCardSize: SKCardSize = .standard
    var libraryPresentation: SKLibraryPresentation = .list
    var libraryRowHeight: Double = 1.0
    var libraryArtworkVisible = true
    var libraryArtworkSize: Double = 1.0
    var gridColumns: Int = 2
    var showMetadata = true
    var showTabLabels = true
    var compactMiniPlayer = false
    var densityScale: Double = 1.0        // 0.8 compact … 1.2 spacious

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        homeSectionOrder = try c.decodeIfPresent([SKHomeSection].self, forKey: .homeSectionOrder) ?? SKHomeSection.allCases
        hiddenHomeSections = try c.decodeIfPresent([SKHomeSection].self, forKey: .hiddenHomeSections) ?? []
        homeCardSize = try c.decodeIfPresent(SKCardSize.self, forKey: .homeCardSize) ?? .standard
        libraryPresentation = try c.decodeIfPresent(SKLibraryPresentation.self, forKey: .libraryPresentation) ?? .list
        libraryRowHeight = try c.decodeIfPresent(Double.self, forKey: .libraryRowHeight) ?? 1.0
        libraryArtworkVisible = try c.decodeIfPresent(Bool.self, forKey: .libraryArtworkVisible) ?? true
        libraryArtworkSize = try c.decodeIfPresent(Double.self, forKey: .libraryArtworkSize) ?? 1.0
        gridColumns = try c.decodeIfPresent(Int.self, forKey: .gridColumns) ?? 2
        showMetadata = try c.decodeIfPresent(Bool.self, forKey: .showMetadata) ?? true
        showTabLabels = try c.decodeIfPresent(Bool.self, forKey: .showTabLabels) ?? true
        compactMiniPlayer = try c.decodeIfPresent(Bool.self, forKey: .compactMiniPlayer) ?? false
        densityScale = try c.decodeIfPresent(Double.self, forKey: .densityScale) ?? 1.0
    }
}

// MARK: - Typography style

struct SKTypographyStyle: Codable, Hashable, Sendable {
    var base = SKTextStyle()
    var headings = SKTextStyle()
    var body = SKTextStyle()
    var captions = SKTextStyle()
    var songTitle = SKTextStyle()
    var artistName = SKTextStyle()
    var playlistTitle = SKTextStyle()
    var navigationTitle = SKTextStyle()
    var numeric = SKTextStyle()
    var sizeScale: Double = 1.0           // global scale on top of per-category
    var respectDynamicType = true
    var customFonts: [SKImportedFont] = []

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        base = try c.decodeIfPresent(SKTextStyle.self, forKey: .base) ?? SKTextStyle()
        headings = try c.decodeIfPresent(SKTextStyle.self, forKey: .headings) ?? SKTextStyle()
        body = try c.decodeIfPresent(SKTextStyle.self, forKey: .body) ?? SKTextStyle()
        captions = try c.decodeIfPresent(SKTextStyle.self, forKey: .captions) ?? SKTextStyle()
        songTitle = try c.decodeIfPresent(SKTextStyle.self, forKey: .songTitle) ?? SKTextStyle()
        artistName = try c.decodeIfPresent(SKTextStyle.self, forKey: .artistName) ?? SKTextStyle()
        playlistTitle = try c.decodeIfPresent(SKTextStyle.self, forKey: .playlistTitle) ?? SKTextStyle()
        navigationTitle = try c.decodeIfPresent(SKTextStyle.self, forKey: .navigationTitle) ?? SKTextStyle()
        numeric = try c.decodeIfPresent(SKTextStyle.self, forKey: .numeric) ?? SKTextStyle()
        sizeScale = try c.decodeIfPresent(Double.self, forKey: .sizeScale) ?? 1.0
        respectDynamicType = try c.decodeIfPresent(Bool.self, forKey: .respectDynamicType) ?? true
        customFonts = try c.decodeIfPresent([SKImportedFont].self, forKey: .customFonts) ?? []
    }
}

/// A user-imported font validated and copied into StyleKit storage.
struct SKImportedFont: Codable, Hashable, Sendable, Identifiable {
    var id: String = UUID().uuidString
    var postScriptName: String
    var displayName: String
    var fileName: String                 // relative to StyleKit/Fonts/

    init(postScriptName: String, displayName: String, fileName: String) {
        self.postScriptName = postScriptName
        self.displayName = displayName
        self.fileName = fileName
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        postScriptName = try c.decode(String.self, forKey: .postScriptName)
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? postScriptName
        fileName = try c.decode(String.self, forKey: .fileName)
    }
}

// MARK: - Motion style

enum SKMotionPreset: String, Codable, Sendable, CaseIterable, Identifiable {
    case system, smooth, snappy, fluid, cinematic, elastic, minimal, `static`

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .system: return String(localized: "System")
        case .smooth: return String(localized: "Smooth")
        case .snappy: return String(localized: "Snappy")
        case .fluid: return String(localized: "Fluid")
        case .cinematic: return String(localized: "Cinematic")
        case .elastic: return String(localized: "Elastic")
        case .minimal: return String(localized: "Minimal")
        case .static: return String(localized: "Static")
        }
    }
}

struct SKMotionStyle: Codable, Hashable, Sendable {
    var preset: SKMotionPreset = .system
    var speedMultiplier: Double = 1.0     // >1 = faster (divides durations)
    var transitionDuration: Double = 1.0  // multiplier on base durations
    var springResponse: Double = 0.5
    var springDamping: Double = 0.85
    var gestureResponse: Double = 1.0
    var sheetTransitions = true
    var playerPresentation = true
    var artworkTransitions = true
    var lyricsTransitions = true
    var cardAnimations = true
    var buttonFeedback = true
    var navigationTransitions = true
    var listInsertion = true
    var scrollEffects = true
    var backgroundMotion = true
    var parallaxIntensity: Double = 0.5
    var matchedGeometry = true
    var reducedAnimationMode = false
    var disableOptionalAnimations = false

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        preset = try c.decodeIfPresent(SKMotionPreset.self, forKey: .preset) ?? .system
        speedMultiplier = try c.decodeIfPresent(Double.self, forKey: .speedMultiplier) ?? 1.0
        transitionDuration = try c.decodeIfPresent(Double.self, forKey: .transitionDuration) ?? 1.0
        springResponse = try c.decodeIfPresent(Double.self, forKey: .springResponse) ?? 0.5
        springDamping = try c.decodeIfPresent(Double.self, forKey: .springDamping) ?? 0.85
        gestureResponse = try c.decodeIfPresent(Double.self, forKey: .gestureResponse) ?? 1.0
        sheetTransitions = try c.decodeIfPresent(Bool.self, forKey: .sheetTransitions) ?? true
        playerPresentation = try c.decodeIfPresent(Bool.self, forKey: .playerPresentation) ?? true
        artworkTransitions = try c.decodeIfPresent(Bool.self, forKey: .artworkTransitions) ?? true
        lyricsTransitions = try c.decodeIfPresent(Bool.self, forKey: .lyricsTransitions) ?? true
        cardAnimations = try c.decodeIfPresent(Bool.self, forKey: .cardAnimations) ?? true
        buttonFeedback = try c.decodeIfPresent(Bool.self, forKey: .buttonFeedback) ?? true
        navigationTransitions = try c.decodeIfPresent(Bool.self, forKey: .navigationTransitions) ?? true
        listInsertion = try c.decodeIfPresent(Bool.self, forKey: .listInsertion) ?? true
        scrollEffects = try c.decodeIfPresent(Bool.self, forKey: .scrollEffects) ?? true
        backgroundMotion = try c.decodeIfPresent(Bool.self, forKey: .backgroundMotion) ?? true
        parallaxIntensity = try c.decodeIfPresent(Double.self, forKey: .parallaxIntensity) ?? 0.5
        matchedGeometry = try c.decodeIfPresent(Bool.self, forKey: .matchedGeometry) ?? true
        reducedAnimationMode = try c.decodeIfPresent(Bool.self, forKey: .reducedAnimationMode) ?? false
        disableOptionalAnimations = try c.decodeIfPresent(Bool.self, forKey: .disableOptionalAnimations) ?? false
    }
}

// MARK: - Visual effects (shader pipeline)

/// A declarative layer in the validated effect pipeline. Only `EffectID`
/// values in `SKVisualEffectsEngine.registry` can be rendered; imported
/// profiles can reference these and nothing else.
enum SKEffectID: String, Codable, Sendable, CaseIterable, Identifiable {
    case bloom, glow, gaussianBlur, directionalBlur, chromaticAberration,
         noise, filmGrain, ripple, waveDistortion, gradientAnimation,
         colorDisplacement, aurora, glassDistortion, liquid, vignette,
         pixelation, halftone, scanlines, particles, lightRays, spotlight,
         audioReactive, spectrumReactive, artworkReactive

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .bloom: return String(localized: "Bloom")
        case .glow: return String(localized: "Glow")
        case .gaussianBlur: return String(localized: "Gaussian Blur")
        case .directionalBlur: return String(localized: "Directional Blur")
        case .chromaticAberration: return String(localized: "Chromatic Aberration")
        case .noise: return String(localized: "Noise")
        case .filmGrain: return String(localized: "Film Grain")
        case .ripple: return String(localized: "Ripple")
        case .waveDistortion: return String(localized: "Wave Distortion")
        case .gradientAnimation: return String(localized: "Gradient Animation")
        case .colorDisplacement: return String(localized: "Color Displacement")
        case .aurora: return String(localized: "Aurora")
        case .glassDistortion: return String(localized: "Glass Distortion")
        case .liquid: return String(localized: "Liquid")
        case .vignette: return String(localized: "Vignette")
        case .pixelation: return String(localized: "Pixelation")
        case .halftone: return String(localized: "Halftone")
        case .scanlines: return String(localized: "Scanlines")
        case .particles: return String(localized: "Particles")
        case .lightRays: return String(localized: "Light Rays")
        case .spotlight: return String(localized: "Spotlight")
        case .audioReactive: return String(localized: "Audio Reactive")
        case .spectrumReactive: return String(localized: "Spectrum")
        case .artworkReactive: return String(localized: "Artwork Reactive")
        }
    }

    /// Whether the engine can render this layer without GPU shader support.
    var isSwiftUIRenderable: Bool {
        switch self {
        case .bloom, .glow, .gaussianBlur, .filmGrain, .gradientAnimation,
             .aurora, .vignette, .scanlines, .particles, .lightRays, .spotlight,
             .noise:
            return true
        default:
            return false
        }
    }
}

struct SKEffectLayer: Codable, Hashable, Sendable, Identifiable {
    var id: String = UUID().uuidString
    var effect: SKEffectID
    var enabled = true
    var intensity: Double = 0.5
    var speed: Double = 1.0
    var colorHex: String?
    var opacity: Double = 1.0
    var scale: Double = 1.0
    var frequency: Double = 1.0
    var quality: Double = 1.0            // 0…1 render-quality hint

    init(effect: SKEffectID) {
        self.effect = effect
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        effect = try c.decode(SKEffectID.self, forKey: .effect)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        intensity = try c.decodeIfPresent(Double.self, forKey: .intensity) ?? 0.5
        speed = try c.decodeIfPresent(Double.self, forKey: .speed) ?? 1.0
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex)
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? 1.0
        scale = try c.decodeIfPresent(Double.self, forKey: .scale) ?? 1.0
        frequency = try c.decodeIfPresent(Double.self, forKey: .frequency) ?? 1.0
        quality = try c.decodeIfPresent(Double.self, forKey: .quality) ?? 1.0
    }
}

struct SKEffectsStyle: Codable, Hashable, Sendable {
    /// Ordered validated pipeline; max layers enforced by validation.
    var layers: [SKEffectLayer] = []
    var audioReactiveEnabled = false
    var qualityCap: Double = 1.0

    static let maxLayers = 6

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        layers = try c.decodeIfPresent([SKEffectLayer].self, forKey: .layers) ?? []
        audioReactiveEnabled = try c.decodeIfPresent(Bool.self, forKey: .audioReactiveEnabled) ?? false
        qualityCap = try c.decodeIfPresent(Double.self, forKey: .qualityCap) ?? 1.0
    }
}

// MARK: - Haptics style

enum SKHapticAction: String, Codable, Sendable, CaseIterable, Identifiable {
    case playPause, trackSkip, seek, slider, volume, shuffle, repeatToggle,
         favorite, playlistAction, download, navigation, button, longPress,
         contextMenu, lyrics, djAction, styleSelection, success, warning, error

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .playPause: return String(localized: "Play & Pause")
        case .trackSkip: return String(localized: "Track Skipping")
        case .seek: return String(localized: "Seeking")
        case .slider: return String(localized: "Progress Slider")
        case .volume: return String(localized: "Volume")
        case .shuffle: return String(localized: "Shuffle")
        case .repeatToggle: return String(localized: "Repeat")
        case .favorite: return String(localized: "Favorites")
        case .playlistAction: return String(localized: "Playlist Actions")
        case .download: return String(localized: "Downloads")
        case .navigation: return String(localized: "Navigation")
        case .button: return String(localized: "Button Taps")
        case .longPress: return String(localized: "Long Presses")
        case .contextMenu: return String(localized: "Context Menus")
        case .lyrics: return String(localized: "Lyrics")
        case .djAction: return String(localized: "DJ Actions")
        case .styleSelection: return String(localized: "Style Selection")
        case .success: return String(localized: "Success")
        case .warning: return String(localized: "Warnings")
        case .error: return String(localized: "Errors")
        }
    }
}

enum SKHapticsPreset: String, Codable, Sendable, CaseIterable, Identifiable {
    case system, subtle, balanced, expressive, disabled

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .system: return String(localized: "System")
        case .subtle: return String(localized: "Subtle")
        case .balanced: return String(localized: "Balanced")
        case .expressive: return String(localized: "Expressive")
        case .disabled: return String(localized: "Disabled")
        }
    }
}

struct SKHapticEvent: Codable, Hashable, Sendable {
    var delay: Double = 0
    var kind: String = "impact"           // impact | selection | success | warning | error
    var intensity: Double = 1.0
    var sharpness: Double = 0.5

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        delay = try c.decodeIfPresent(Double.self, forKey: .delay) ?? 0
        kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? "impact"
        intensity = try c.decodeIfPresent(Double.self, forKey: .intensity) ?? 1.0
        sharpness = try c.decodeIfPresent(Double.self, forKey: .sharpness) ?? 0.5
    }
}

struct SKHapticsStyle: Codable, Hashable, Sendable {
    var preset: SKHapticsPreset = .system
    var globalEnabled = true
    var intensity: Double = 1.0
    var sharpness: Double = 0.5
    var disabledActions: [SKHapticAction] = []
    /// Custom validated sequences keyed by action.
    var customSequences: [SKHapticAction: [SKHapticEvent]] = [:]

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        preset = try c.decodeIfPresent(SKHapticsPreset.self, forKey: .preset) ?? .system
        globalEnabled = try c.decodeIfPresent(Bool.self, forKey: .globalEnabled) ?? true
        intensity = try c.decodeIfPresent(Double.self, forKey: .intensity) ?? 1.0
        sharpness = try c.decodeIfPresent(Double.self, forKey: .sharpness) ?? 0.5
        disabledActions = try c.decodeIfPresent([SKHapticAction].self, forKey: .disabledActions) ?? []
        customSequences = try c.decodeIfPresent([SKHapticAction: [SKHapticEvent]].self, forKey: .customSequences) ?? [:]
    }

    var effectiveEnabled: Bool {
        globalEnabled && preset != .disabled
    }

    var effectiveIntensity: Double {
        switch preset {
        case .subtle: return intensity * 0.55
        case .expressive: return min(1.5, intensity * 1.3)
        case .system, .balanced, .disabled: return intensity
        }
    }

    func isEnabled(_ action: SKHapticAction) -> Bool {
        effectiveEnabled && !disabledActions.contains(action)
    }
}

// MARK: - Component style

struct SKComponentStyle: Codable, Hashable, Sendable {
    var buttonCornerRadius: Double = 1.0    // multiplier
    var cardCornerRadius: Double = 1.0
    var cardStyle: String = "glass"         // glass | frosted | solid | minimal
    var sliderThickness: Double = 1.0
    var toggleTintHex: String?
    var progressTintHex: String?
    var searchFieldStyle: String = "system" // system | prominent | minimal
    var selectionIndicator: String = "accent" // accent | underline | capsule
    var badgeStyle: String = "capsule"
    var separatorVisible = true
    var artworkCornerRadius: Double = 1.0
    var buttonShadows = false
    var borderOpacity: Double = 0.15

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        buttonCornerRadius = try c.decodeIfPresent(Double.self, forKey: .buttonCornerRadius) ?? 1.0
        cardCornerRadius = try c.decodeIfPresent(Double.self, forKey: .cardCornerRadius) ?? 1.0
        cardStyle = try c.decodeIfPresent(String.self, forKey: .cardStyle) ?? "glass"
        sliderThickness = try c.decodeIfPresent(Double.self, forKey: .sliderThickness) ?? 1.0
        toggleTintHex = try c.decodeIfPresent(String.self, forKey: .toggleTintHex)
        progressTintHex = try c.decodeIfPresent(String.self, forKey: .progressTintHex)
        searchFieldStyle = try c.decodeIfPresent(String.self, forKey: .searchFieldStyle) ?? "system"
        selectionIndicator = try c.decodeIfPresent(String.self, forKey: .selectionIndicator) ?? "accent"
        badgeStyle = try c.decodeIfPresent(String.self, forKey: .badgeStyle) ?? "capsule"
        separatorVisible = try c.decodeIfPresent(Bool.self, forKey: .separatorVisible) ?? true
        artworkCornerRadius = try c.decodeIfPresent(Double.self, forKey: .artworkCornerRadius) ?? 1.0
        buttonShadows = try c.decodeIfPresent(Bool.self, forKey: .buttonShadows) ?? false
        borderOpacity = try c.decodeIfPresent(Double.self, forKey: .borderOpacity) ?? 0.15
    }
}

// MARK: - Audio Experience style
//
// Thin profile layer over AudioExperienceKit — the SDK stays authoritative for
// DSP. This config stores which existing engine features a profile prefers so a
// style can carry audio intent without duplicating audio processing.

struct SKAudioExperienceStyle: Codable, Hashable, Sendable {
    var enabled: Bool?                    // nil = leave current state untouched
    var presetName: String?               // AE preset name, when present
    var bass: Double?                     // -12…+12 dB
    var treble: Double?
    var midrange: Double?
    var preampGain: Double?               // -12…+12 dB
    var loudnessNormalization: Bool?
    var stereoBalance: Double?            // -1…1
    var stereoWidth: Double?              // 0…2
    var crossfadeSeconds: Double?
    var gapless: Bool?
    var effectsBypassed: Bool?
    var spatialMode: String?              // engine-defined spatial preset id
    var intelligentVolume: Bool?
    var perSongOverrides: [String: String] = [:]   // song id -> AE preset name

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled)
        presetName = try c.decodeIfPresent(String.self, forKey: .presetName)
        bass = try c.decodeIfPresent(Double.self, forKey: .bass)
        treble = try c.decodeIfPresent(Double.self, forKey: .treble)
        midrange = try c.decodeIfPresent(Double.self, forKey: .midrange)
        preampGain = try c.decodeIfPresent(Double.self, forKey: .preampGain)
        loudnessNormalization = try c.decodeIfPresent(Bool.self, forKey: .loudnessNormalization)
        stereoBalance = try c.decodeIfPresent(Double.self, forKey: .stereoBalance)
        stereoWidth = try c.decodeIfPresent(Double.self, forKey: .stereoWidth)
        crossfadeSeconds = try c.decodeIfPresent(Double.self, forKey: .crossfadeSeconds)
        gapless = try c.decodeIfPresent(Bool.self, forKey: .gapless)
        effectsBypassed = try c.decodeIfPresent(Bool.self, forKey: .effectsBypassed)
        spatialMode = try c.decodeIfPresent(String.self, forKey: .spatialMode)
        intelligentVolume = try c.decodeIfPresent(Bool.self, forKey: .intelligentVolume)
        perSongOverrides = try c.decodeIfPresent([String: String].self, forKey: .perSongOverrides) ?? [:]
    }
}
