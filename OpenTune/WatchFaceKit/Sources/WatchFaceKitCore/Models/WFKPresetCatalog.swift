import Foundation

/// The 25 shipped Listenify design presets. They are Listenify design presets,
/// not new Apple system watch face types: every preset is an in-app design
/// (editor preview, WidgetKit complications and Watch Face Mode) unless a
/// validated native `.watchface` package is registered for it.
public enum WFKPresetCatalog {
    public static let identifierPrefix = "com.listenify.face."

    public static let all: [WFKFaceTemplate] = buildAll()

    public static var ids: [String] { all.map(\.id) }

    public static func template(id: String) -> WFKFaceTemplate? {
        all.first { $0.id == id }
    }

    // MARK: Shared option sets

    private static let allOptions: [WFKCustomizationOption] = WFKCustomizationOption.allCases
    private static let noArtworkOptions: [WFKCustomizationOption] = [
        .primaryColor, .secondaryColor, .accentColor, .backgroundColor,
        .gradientAppearance, .backgroundOverlays, .typographyPresets,
        .clockPositioning, .clockStyles, .complicationVisibility, .complicationPlacement,
    ]
    private static let artworkAndColorOptions: [WFKCustomizationOption] = [
        .primaryColor, .secondaryColor, .accentColor, .backgroundColor,
        .artworkSelection, .artworkCropping, .artworkPosition, .imageBrightness,
        .imageContrast, .blurIntensity, .gradientAppearance, .backgroundOverlays,
        .dynamicArtwork, .typographyPresets, .clockPositioning, .clockStyles,
        .complicationVisibility, .complicationPlacement,
    ]
    private static let informationOptions: [WFKCustomizationOption] = [
        .primaryColor, .accentColor, .backgroundColor, .gradientAppearance,
        .backgroundOverlays, .typographyPresets, .clockPositioning, .clockStyles,
        .complicationVisibility, .complicationPlacement,
    ]

    private static let allSlots: [WFKComplicationSlot] = [
        .topLeft, .topRight, .center, .bottom, .bottomLeft, .bottomRight, .inline, .corner,
    ]

    private static let fullArtwork = WFKArtworkCapabilities(
        supportsArtwork: true, supportsCustomImage: true, supportsDynamicArtwork: true,
        supportsGeneratedPalette: true, requiresArtwork: false
    )
    private static let paletteOnly = WFKArtworkCapabilities(
        supportsArtwork: false, supportsCustomImage: false, supportsDynamicArtwork: false,
        supportsGeneratedPalette: true, requiresArtwork: false
    )

    private static let inAppNote = "Colors, artwork, typography and complications are drawn by Listenify. Matching them on a system watch face needs the Apple Watch editor unless a validated native template is installed."

    // MARK: Builder

    private static func color(_ hex: String) -> WFKColorComponents {
        WFKColorComponents(hex: hex) ?? .white
    }

    private static func palette(_ primary: String, _ secondary: String, _ accent: String, _ background: String) -> WFKColorPalette {
        WFKColorPalette(
            primary: color(primary),
            secondary: color(secondary),
            accent: color(accent),
            background: color(background),
            text: nil,
            isAutomatic: false
        ).ensuringContrast()
    }

    private static func style(
        _ palette: WFKColorPalette,
        typography: WFKTypographyPreset = .rounded,
        clock: WFKClockStyle = .digital,
        clockPosition: WFKClockPosition = .top,
        showsClock: Bool = true,
        artworkSource: WFKArtworkSource = .none,
        gradient: WFKArtworkGradientStyle = .none,
        overlay: WFKBackgroundOverlay = .none,
        brightness: Double = 0,
        contrast: Double = 1,
        blur: Double = 0,
        dynamicArtwork: Bool = false,
        showsComplications: Bool = true
    ) -> WFKFaceStyle {
        WFKFaceStyle(
            palette: palette,
            typography: typography,
            clockStyle: clock,
            clockPosition: clockPosition,
            showsClock: showsClock,
            artwork: WFKArtworkConfiguration(
                source: artworkSource,
                crop: .full,
                position: .center,
                brightness: brightness,
                contrast: contrast,
                blur: blur,
                gradient: gradient,
                overlay: overlay,
                dynamicArtwork: dynamicArtwork
            ),
            showsComplications: showsComplications
        )
    }

    private static func make(
        _ slug: String,
        _ name: String,
        _ summary: String,
        category: WFKFaceCategory,
        preview: WFKTemplatePreviewKind,
        style: WFKFaceStyle,
        needsArtwork: Bool = false,
        options: [WFKCustomizationOption],
        slots: [WFKComplicationSlot],
        artwork: WFKArtworkCapabilities,
        restrictions: [String] = [],
        keywords: [String] = []
    ) -> WFKFaceTemplate {
        WFKFaceTemplate(
            id: identifierPrefix + slug,
            displayName: name,
            summary: summary,
            category: category,
            supportedModels: nil,
            minimumWatchOSVersion: "9.0",
            customizationOptions: options,
            complicationSlots: slots,
            artworkCapabilities: artwork,
            nativeCapability: .unavailable(reason: "Listenify does not bundle a validated .watchface file for this preset."),
            preview: WFKTemplatePreview(kind: preview, style: style, needsArtwork: needsArtwork),
            requiredAssets: [],
            compatibilityRestrictions: restrictions,
            keywords: keywords
        )
    }

    // MARK: The 25 presets

    private static func buildAll() -> [WFKFaceTemplate] {
        [
            // Artwork
            make(
                "artwork", "Listenify Artwork",
                "Album artwork takes the whole face, with colors extracted from the cover.",
                category: .artwork, preview: .artwork,
                style: style(WFKColorPalette.listenifyDefault, artworkSource: .nowPlaying, gradient: .linearVertical, overlay: .bottomScrim, dynamicArtwork: true),
                needsArtwork: true, options: artworkAndColorOptions, slots: allSlots, artwork: fullArtwork,
                restrictions: [inAppNote], keywords: ["album", "cover", "artwork", "now playing"]
            ),
            make(
                "modular", "Listenify Modular",
                "Music information and shortcuts in a clean modular layout.",
                category: .information, preview: .modular,
                style: style(
                    palette("#4D9EFF", "#5856D6", "#34C759", "#070B12"),
                    clock: .minimalDigital, clockPosition: .top, gradient: .linearVertical
                ),
                options: informationOptions, slots: allSlots, artwork: paletteOnly,
                restrictions: [inAppNote], keywords: ["modular", "complications", "shortcuts"]
            ),
            make(
                "analog", "Listenify Analog",
                "A classic analog-inspired design with warm tones.",
                category: .classic, preview: .analog,
                style: style(
                    palette("#E8D8B0", "#8C7A5B", "#D4A24C", "#12100D"),
                    typography: .serif, clock: .analog, clockPosition: .center,
                    gradient: .radial, overlay: .vignette
                ),
                options: [.primaryColor, .secondaryColor, .accentColor, .backgroundColor, .gradientAppearance, .backgroundOverlays, .typographyPresets, .clockStyles, .complicationVisibility, .complicationPlacement],
                slots: [.bottom, .bottomLeft, .bottomRight, .corner], artwork: paletteOnly,
                restrictions: ["The clock style is drawn by Listenify. Apple's Watch app controls the system clock."],
                keywords: ["analog", "classic", "serif"]
            ),
            make(
                "minimal", "Listenify Minimal",
                "Quiet typography and nothing else in the way.",
                category: .classic, preview: .minimal,
                style: style(
                    palette("#F2F2F7", "#A1A1AA", "#E5E5EA", "#0A0A0B"),
                    typography: .light, clock: .minimalDigital, clockPosition: .center
                ),
                options: noArtworkOptions, slots: [.inline, .bottom], artwork: paletteOnly,
                restrictions: [inAppNote], keywords: ["minimal", "clean", "typography"]
            ),
            // Information
            make(
                "rewind", "Listenify Rewind",
                "Your listening statistics from Listenify Rewind on the face.",
                category: .information, preview: .rewind,
                style: style(
                    palette("#FFB020", "#FF5E5B", "#FFD166", "#14110E"),
                    clock: .minimalDigital, clockPosition: .top, artworkSource: .rewind,
                    gradient: .linearDiagonal, overlay: .softDark, dynamicArtwork: true
                ),
                needsArtwork: true, options: informationOptions + [.artworkSelection, .imageBrightness, .imageContrast, .dynamicArtwork],
                slots: [.topLeft, .topRight, .center, .bottom], artwork: fullArtwork,
                restrictions: [inAppNote], keywords: ["rewind", "statistics", "listening"]
            ),
            make(
                "dj", "Listenify DJ",
                "DJ-focused shortcuts beside what is playing now.",
                category: .music, preview: .dj,
                style: style(
                    palette("#B14BFF", "#00E5FF", "#FF3EA5", "#0B0614"),
                    artworkSource: .nowPlaying, gradient: .radial, overlay: .softDark, dynamicArtwork: true
                ),
                needsArtwork: true, options: artworkAndColorOptions, slots: allSlots, artwork: fullArtwork,
                restrictions: [inAppNote], keywords: ["dj", "mix", "shortcuts"]
            ),
            make(
                "workout", "Listenify Workout",
                "Workout music access with the information you need mid-session.",
                category: .information, preview: .workout,
                style: style(
                    palette("#FF6B2C", "#FFD23F", "#34D399", "#0E0F0C"),
                    clockPosition: .topLeading, artworkSource: .downloadedMusic,
                    gradient: .linearDiagonal, overlay: .bottomScrim
                ),
                options: informationOptions + [.artworkSelection, .imageBrightness, .imageContrast, .blurIntensity],
                slots: [.topLeft, .topRight, .center, .bottom, .corner], artwork: fullArtwork,
                restrictions: [inAppNote, "Listenify does not start or record workouts."], keywords: ["workout", "gym", "run"]
            ),
            make(
                "offline", "Listenify Offline",
                "Downloaded music access that works without a connection.",
                category: .information, preview: .offline,
                style: style(
                    palette("#3DDC97", "#2B8A6E", "#A7F3D0", "#06110D"),
                    artworkSource: .downloadedMusic, gradient: .linearVertical, overlay: .softDark
                ),
                options: informationOptions + [.artworkSelection, .imageBrightness, .imageContrast],
                slots: [.topLeft, .topRight, .center, .bottom], artwork: fullArtwork,
                restrictions: [inAppNote], keywords: ["offline", "downloads", "no connection"]
            ),
            // Style / artwork
            make(
                "vinyl", "Listenify Vinyl",
                "A vinyl-record inspired frame around your artwork.",
                category: .artwork, preview: .vinyl,
                style: style(
                    palette("#E7C27D", "#8A5A32", "#F4E3C1", "#0D0906"),
                    typography: .serif, clock: .analog, clockPosition: .center,
                    artworkSource: .nowPlaying, gradient: .radial, overlay: .vignette, dynamicArtwork: true
                ),
                needsArtwork: true, options: artworkAndColorOptions, slots: [.bottomLeft, .bottomRight, .bottom, .corner], artwork: fullArtwork,
                restrictions: [inAppNote], keywords: ["vinyl", "record", "analog"]
            ),
            make(
                "neon", "Listenify Neon",
                "Bright accent colors on a dark field.",
                category: .style, preview: .neon,
                style: style(
                    palette("#39FF14", "#FF10F0", "#00F0FF", "#030303"),
                    clock: .digital, clockPosition: .top, gradient: .linearDiagonal, overlay: .vignette
                ),
                options: noArtworkOptions, slots: allSlots, artwork: paletteOnly,
                restrictions: [inAppNote], keywords: ["neon", "bright", "vivid"]
            ),
            make(
                "gradient", "Listenify Gradient",
                "Smooth color gradients with no artwork needed.",
                category: .style, preview: .gradient,
                style: style(
                    palette("#FF5F6D", "#FFC371", "#7F5AF0", "#160B1F"),
                    clock: .minimalDigital, clockPosition: .top, gradient: .linearDiagonal
                ),
                options: noArtworkOptions + [.gradientAppearance], slots: allSlots, artwork: paletteOnly,
                restrictions: [inAppNote], keywords: ["gradient", "color", "smooth"]
            ),
            make(
                "midnight", "Listenify Midnight",
                "Deep black with a single cool highlight.",
                category: .style, preview: .midnight,
                style: style(
                    palette("#2C3E70", "#16213E", "#4D6BFE", "#000000"),
                    clock: .minimalDigital, clockPosition: .top
                ),
                options: noArtworkOptions, slots: [.topLeft, .topRight, .bottom, .inline], artwork: paletteOnly,
                restrictions: [inAppNote], keywords: ["midnight", "black", "dark"]
            ),
            make(
                "mono", "Listenify Mono",
                "Monochromatic styling with black and white artwork.",
                category: .style, preview: .mono,
                style: style(
                    palette("#FFFFFF", "#9CA3AF", "#E5E7EB", "#000000"),
                    artworkSource: .nowPlaying, overlay: .softDark, contrast: 1.1
                ),
                needsArtwork: true, options: artworkAndColorOptions, slots: [.topLeft, .topRight, .center, .bottom, .inline], artwork: fullArtwork,
                restrictions: [inAppNote], keywords: ["mono", "black and white", "monochrome"]
            ),
            make(
                "spectrum", "Listenify Spectrum",
                "Multicolor artwork styling that follows the cover colors.",
                category: .style, preview: .spectrum,
                style: style(
                    palette("#FF3B30", "#5856D6", "#34C759", "#0A0A0F"),
                    artworkSource: .nowPlaying, gradient: .linearDiagonal, overlay: .artworkTint, dynamicArtwork: true
                ),
                needsArtwork: true, options: artworkAndColorOptions, slots: allSlots, artwork: fullArtwork,
                restrictions: [inAppNote], keywords: ["spectrum", "multicolor", "colors"]
            ),
            // Artwork selections
            make(
                "artist", "Listenify Artist",
                "Artwork for a favorite artist.",
                category: .artwork, preview: .artist,
                style: style(
                    palette("#FF7A59", "#C13584", "#FFD166", "#120B12"),
                    clockPosition: .bottomLeading, gradient: .linearVertical, overlay: .bottomScrim
                ),
                needsArtwork: true, options: artworkAndColorOptions, slots: [.topLeft, .topRight, .bottom, .corner], artwork: fullArtwork,
                restrictions: [inAppNote, "Choose an artist from your library in the artwork step."], keywords: ["artist", "favorite"]
            ),
            make(
                "album", "Listenify Album",
                "Artwork for a selected album.",
                category: .artwork, preview: .album,
                style: style(
                    palette("#5AC8FA", "#5856D6", "#FFCC00", "#0A0C12"),
                    clockPosition: .bottom, gradient: .linearVertical, overlay: .bottomScrim
                ),
                needsArtwork: true, options: artworkAndColorOptions, slots: [.topLeft, .topRight, .bottom, .center], artwork: fullArtwork,
                restrictions: [inAppNote, "Choose an album from your library in the artwork step."], keywords: ["album", "cover"]
            ),
            // Music
            make(
                "playlist", "Listenify Playlist",
                "A playlist-oriented design with playlist and library shortcuts.",
                category: .music, preview: .playlist,
                style: style(
                    palette("#AF52DE", "#5E5CE6", "#64D2FF", "#0D0A14"),
                    gradient: .radial, overlay: .softDark
                ),
                options: informationOptions + [.artworkSelection, .imageBrightness, .imageContrast, .blurIntensity],
                slots: [.topLeft, .topRight, .center, .bottom, .corner], artwork: fullArtwork,
                restrictions: [inAppNote], keywords: ["playlist", "mix", "collection"]
            ),
            make(
                "favorites", "Listenify Favorites",
                "Favorite music shortcuts with your liked songs close by.",
                category: .music, preview: .favorites,
                style: style(
                    palette("#FF2D55", "#FF6482", "#FFB3C7", "#14070B"),
                    artworkSource: .favoriteSongs, gradient: .linearDiagonal, overlay: .softDark, dynamicArtwork: true
                ),
                needsArtwork: true, options: artworkAndColorOptions, slots: [.topLeft, .topRight, .center, .bottom], artwork: fullArtwork,
                restrictions: [inAppNote], keywords: ["favorites", "liked", "heart"]
            ),
            make(
                "radio", "Listenify Radio",
                "Internet radio access next to a warm color field.",
                category: .music, preview: .radio,
                style: style(
                    palette("#FF9F0A", "#FF453A", "#FFD60A", "#120C05"),
                    gradient: .radial
                ),
                options: informationOptions, slots: [.topLeft, .topRight, .center, .bottom, .corner], artwork: fullArtwork,
                restrictions: [inAppNote, "Radio availability depends on Listenify's radio service and connection."], keywords: ["radio", "stations", "internet"]
            ),
            make(
                "discovery", "Listenify Discovery",
                "Music discovery shortcuts built around recently played music.",
                category: .music, preview: .discovery,
                style: style(
                    palette("#64D2FF", "#0A84FF", "#BF5AF2", "#050B12"),
                    artworkSource: .recentlyPlayed, gradient: .linearDiagonal, overlay: .softDark, dynamicArtwork: true
                ),
                needsArtwork: true, options: artworkAndColorOptions, slots: [.topLeft, .topRight, .center, .bottom, .corner], artwork: fullArtwork,
                restrictions: [inAppNote], keywords: ["discovery", "new music", "recents"]
            ),
            // Brand
            make(
                "studio", "Listenify Studio",
                "An audio-experience inspired look with a studio color wash.",
                category: .brand, preview: .studio,
                style: style(
                    palette("#E5C07B", "#56B6C2", "#C678DD", "#0B0D10"),
                    artworkSource: .mostPlayed, gradient: .linearDiagonal, overlay: .artworkTint, dynamicArtwork: true
                ),
                needsArtwork: true, options: artworkAndColorOptions, slots: allSlots, artwork: fullArtwork,
                restrictions: [inAppNote], keywords: ["studio", "audio", "production"]
            ),
            make(
                "classic", "Listenify Classic",
                "Traditional styling with an analog center clock.",
                category: .classic, preview: .classic,
                style: style(
                    palette("#F5F1E8", "#B8B0A1", "#C9A227", "#101010"),
                    typography: .serif, clock: .analog, clockPosition: .center,
                    gradient: .radial, overlay: .vignette
                ),
                options: [.primaryColor, .secondaryColor, .accentColor, .backgroundColor, .gradientAppearance, .backgroundOverlays, .typographyPresets, .clockStyles, .complicationVisibility, .complicationPlacement],
                slots: [.bottom, .bottomLeft, .bottomRight, .corner], artwork: paletteOnly,
                restrictions: ["The clock style is drawn by Listenify. Apple's Watch app controls the system clock."],
                keywords: ["classic", "traditional", "analog"]
            ),
            make(
                "ambient", "Listenify Ambient",
                "Soft atmospheric colors over a blurred cover.",
                category: .style, preview: .ambient,
                style: style(
                    palette("#8EC5FC", "#E0C3FC", "#A1FFCE", "#0A0E17"),
                    clock: .minimalDigital, clockPosition: .top,
                    artworkSource: .nowPlaying, gradient: .radial, overlay: .softDark,
                    brightness: 0.08, blur: 0.55, dynamicArtwork: true
                ),
                needsArtwork: true, options: artworkAndColorOptions, slots: [.center, .bottom, .inline], artwork: fullArtwork,
                restrictions: [inAppNote], keywords: ["ambient", "soft", "blur"]
            ),
            make(
                "focus", "Listenify Focus",
                "Minimal distractions: one clock and one line of information.",
                category: .classic, preview: .focus,
                style: style(
                    palette("#E5E7EB", "#6B7280", "#93C5FD", "#09090B"),
                    typography: .light, clock: .minimalDigital, clockPosition: .center
                ),
                options: noArtworkOptions, slots: [.inline], artwork: paletteOnly,
                restrictions: [inAppNote], keywords: ["focus", "minimal", "quiet"]
            ),
            make(
                "signature", "Listenify Signature",
                "Listenify branding with a soft red and indigo glow.",
                category: .brand, preview: .signature,
                style: style(
                    palette("#F24555", "#5C3DB8", "#40E08A", "#09090D"),
                    clockPosition: .bottom, gradient: .radial
                ),
                options: informationOptions, slots: [.topLeft, .topRight, .center, .bottom, .inline], artwork: paletteOnly,
                restrictions: [inAppNote], keywords: ["listenify", "signature", "brand"]
            ),
        ]
    }
}
