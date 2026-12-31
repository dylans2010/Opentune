import Foundation

/// Apple Watch model families recognised by Listenify. Identifiers come from
/// Apple's public model-number list; unknown hardware stays `.unknown` and is
/// never assumed to have Always-On Display.
public enum WFKWatchModel: String, Codable, CaseIterable, Hashable, Sendable {
    case series4
    case series5
    case se1
    case series6
    case series7
    case se2
    case series8
    case ultra1
    case series9
    case ultra2
    case unknown

    public var displayName: String {
        switch self {
        case .series4: return "Apple Watch Series 4"
        case .series5: return "Apple Watch Series 5"
        case .se1: return "Apple Watch SE"
        case .series6: return "Apple Watch Series 6"
        case .series7: return "Apple Watch Series 7"
        case .se2: return "Apple Watch SE (2nd generation)"
        case .series8: return "Apple Watch Series 8"
        case .ultra1: return "Apple Watch Ultra"
        case .series9: return "Apple Watch Series 9"
        case .ultra2: return "Apple Watch Ultra 2"
        case .unknown: return "Apple Watch"
        }
    }

    /// Only models with Always-On Display hardware return true. Unknown
    /// models stay false so Listenify never promises AOD behavior it cannot
    /// confirm.
    public var supportsAlwaysOnDisplay: Bool {
        switch self {
        case .series4, .se1, .se2, .unknown: return false
        case .series5, .series6, .series7, .series8, .series9, .ultra1, .ultra2: return true
        }
    }

    /// Maps a hardware identifier (for example `Watch6,18`) to a model family.
    /// Newer identifiers return `.unknown` until this table is updated.
    public static func resolve(identifier: String?) -> WFKWatchModel {
        guard let raw = identifier?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return .unknown
        }
        switch raw {
        case "Watch4,1", "Watch4,2", "Watch4,3", "Watch4,4":
            return .series4
        case "Watch5,1", "Watch5,2", "Watch5,3", "Watch5,4":
            return .series5
        case "Watch5,9", "Watch5,10", "Watch5,11", "Watch5,12":
            return .se1
        case "Watch6,1", "Watch6,2", "Watch6,3", "Watch6,4":
            return .series6
        case "Watch6,6", "Watch6,7", "Watch6,8", "Watch6,9":
            return .series7
        case "Watch6,10", "Watch6,11", "Watch6,12", "Watch6,13":
            return .se2
        case "Watch6,14", "Watch6,15", "Watch6,16", "Watch6,17":
            return .series8
        case "Watch6,18":
            return .ultra1
        case "Watch7,1", "Watch7,2", "Watch7,3", "Watch7,4":
            return .series9
        case "Watch7,5":
            return .ultra2
        default:
            return .unknown
        }
    }
}

public enum WFKFaceCategory: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case artwork
    case information
    case music
    case classic
    case style
    case brand

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .artwork: return "Artwork"
        case .information: return "Information"
        case .music: return "Music"
        case .classic: return "Classic"
        case .style: return "Style"
        case .brand: return "Listenify"
        }
    }

    public var symbol: String {
        switch self {
        case .artwork: return "photo.on.rectangle.angled"
        case .information: return "square.grid.2x2"
        case .music: return "music.note"
        case .classic: return "clock"
        case .style: return "paintpalette"
        case .brand: return "waveform.circle"
        }
    }

    public var subtitle: String {
        switch self {
        case .artwork: return "Album covers and artist images"
        case .information: return "Music data, downloads and statistics"
        case .music: return "DJ, playlists, favorites and discovery"
        case .classic: return "Analog, minimal and traditional looks"
        case .style: return "Color-led looks and moods"
        case .brand: return "Studio and signature Listenify designs"
        }
    }
}

/// Customization controls a template supports. The editor only shows options
/// listed here, and marks every visual-only option as an in-app preview when
/// no validated native face exists.
public enum WFKCustomizationOption: String, Codable, CaseIterable, Hashable, Sendable {
    case primaryColor
    case secondaryColor
    case accentColor
    case backgroundColor
    case artworkSelection
    case artworkCropping
    case artworkPosition
    case imageBrightness
    case imageContrast
    case blurIntensity
    case gradientAppearance
    case backgroundOverlays
    case typographyPresets
    case clockPositioning
    case clockStyles
    case complicationVisibility
    case complicationPlacement
    case dynamicArtwork

    public var title: String {
        switch self {
        case .primaryColor: return "Primary Color"
        case .secondaryColor: return "Secondary Color"
        case .accentColor: return "Accent Color"
        case .backgroundColor: return "Background Color"
        case .artworkSelection: return "Artwork"
        case .artworkCropping: return "Artwork Crop"
        case .artworkPosition: return "Artwork Position"
        case .imageBrightness: return "Image Brightness"
        case .imageContrast: return "Image Contrast"
        case .blurIntensity: return "Blur"
        case .gradientAppearance: return "Gradient"
        case .backgroundOverlays: return "Background Overlay"
        case .typographyPresets: return "Typography"
        case .clockPositioning: return "Clock Position"
        case .clockStyles: return "Clock Style"
        case .complicationVisibility: return "Complications"
        case .complicationPlacement: return "Complication Placement"
        case .dynamicArtwork: return "Music-Reactive Artwork"
        }
    }

    public static let colorOptions: [WFKCustomizationOption] = [
        .primaryColor, .secondaryColor, .accentColor, .backgroundColor,
    ]

    public static let artworkOptions: [WFKCustomizationOption] = [
        .artworkSelection, .artworkCropping, .artworkPosition, .imageBrightness,
        .imageContrast, .blurIntensity, .gradientAppearance, .backgroundOverlays, .dynamicArtwork,
    ]
}

public enum WFKTemplatePreviewKind: String, Codable, Hashable, Sendable, CaseIterable {
    case artwork, modular, analog, minimal, rewind, dj, workout, offline, vinyl, neon
    case gradient, midnight, mono, spectrum, artist, album, playlist, favorites, radio
    case discovery, studio, classic, ambient, focus, signature
}

/// Default look of a template, used for gallery previews and the editor.
public struct WFKTemplatePreview: Codable, Hashable, Sendable {
    public var kind: WFKTemplatePreviewKind
    public var style: WFKFaceStyle
    public var needsArtwork: Bool

    public init(kind: WFKTemplatePreviewKind, style: WFKFaceStyle, needsArtwork: Bool) {
        self.kind = kind
        self.style = style
        self.needsArtwork = needsArtwork
    }
}

/// Whether a preset can lead to a native Apple Watch face installation.
///
/// `validated(identifier:)` is only produced by `WFKTemplateEngine` when a
/// matching, validated `.watchface` package exists in the native template
/// registry. No preset is fabricated from an invented file format.
public enum WFKTemplateNativeCapability: Codable, Hashable, Sendable {
    case unavailable(reason: String)
    case validated(identifier: String)

    public var isValidated: Bool {
        if case .validated = self { return true }
        return false
    }

    public var identifier: String? {
        if case .validated(let identifier) = self { return identifier }
        return nil
    }

    public var unavailableReason: String? {
        if case .unavailable(let reason) = self { return reason }
        return nil
    }
}

/// A supported Listenify face design preset.
public struct WFKFaceTemplate: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var displayName: String
    public var summary: String
    public var category: WFKFaceCategory
    /// `nil` means every recognised Apple Watch model. `.unknown` models are
    /// accepted when the watchOS requirement is met.
    public var supportedModels: [WFKWatchModel]?
    public var minimumWatchOSVersion: String
    public var customizationOptions: [WFKCustomizationOption]
    public var complicationSlots: [WFKComplicationSlot]
    public var artworkCapabilities: WFKArtworkCapabilities
    public var nativeCapability: WFKTemplateNativeCapability
    public var preview: WFKTemplatePreview
    public var requiredAssets: [String]
    public var compatibilityRestrictions: [String]
    public var keywords: [String]

    public init(
        id: String,
        displayName: String,
        summary: String,
        category: WFKFaceCategory,
        supportedModels: [WFKWatchModel]? = nil,
        minimumWatchOSVersion: String = "9.0",
        customizationOptions: [WFKCustomizationOption],
        complicationSlots: [WFKComplicationSlot],
        artworkCapabilities: WFKArtworkCapabilities,
        nativeCapability: WFKTemplateNativeCapability = .unavailable(reason: "Listenify does not bundle a validated .watchface file for this preset."),
        preview: WFKTemplatePreview,
        requiredAssets: [String] = [],
        compatibilityRestrictions: [String] = [],
        keywords: [String] = []
    ) {
        self.id = id
        self.displayName = displayName
        self.summary = summary
        self.category = category
        self.supportedModels = supportedModels
        self.minimumWatchOSVersion = minimumWatchOSVersion
        self.customizationOptions = customizationOptions
        self.complicationSlots = complicationSlots
        self.artworkCapabilities = artworkCapabilities
        self.nativeCapability = nativeCapability
        self.preview = preview
        self.requiredAssets = requiredAssets
        self.compatibilityRestrictions = compatibilityRestrictions
        self.keywords = keywords
    }

    public var renderingMode: WFKRenderingMode {
        nativeCapability.isValidated ? .nativeSystemFace : .inAppSimulated
    }

    public var supportsAllModels: Bool {
        supportedModels == nil || supportedModels?.isEmpty == true
    }

    public func supports(model: WFKWatchModel) -> Bool {
        guard let supportedModels, !supportedModels.isEmpty else { return true }
        if model == .unknown { return true }
        return supportedModels.contains(model)
    }

    public func supports(option: WFKCustomizationOption) -> Bool {
        customizationOptions.contains(option)
    }

    public func supports(sourceKind: WFKArtworkSourceKind) -> Bool {
        artworkCapabilities.supportedSourceKinds.contains(sourceKind)
    }

    public func supports(slot: WFKComplicationSlot) -> Bool {
        complicationSlots.contains(slot)
    }

    public var sortedComplicationSlots: [WFKComplicationSlot] {
        complicationSlots.sorted { $0.displayOrder < $1.displayOrder }
    }

    public var minimumWatchOS: WFKVersionComponents {
        WFKVersionComponents(minimumWatchOSVersion)
    }

    /// A validated native template's identifier replaces the default
    /// "unavailable" capability. Called only by `WFKTemplateEngine`.
    public func validated(with identifier: String?) -> WFKFaceTemplate {
        var copy = self
        if let identifier, !identifier.isEmpty {
            copy.nativeCapability = .validated(identifier: identifier)
        }
        return copy
    }
}

/// A native `.watchface` file that passed validation. Only files exported by
/// Apple's Watch app (or legitimately supplied by a developer) are registered.
public struct WFKNativeTemplateDescriptor: Codable, Hashable, Sendable, Identifiable {
    public enum Origin: String, Codable, Hashable, Sendable {
        case bundled
        case userImported

        public var title: String {
            switch self {
            case .bundled: return "Included with Listenify"
            case .userImported: return "Imported from Watch"
            }
        }
    }

    public var id: String
    /// Preset this package represents, e.g. `com.listenify.face.modular`.
    public var presetID: String
    public var displayName: String
    /// Safe file name (no path separators) inside the native template store.
    public var fileName: String
    public var fileSizeBytes: Int64
    public var origin: Origin
    public var validatedAt: Date

    public init(
        id: String,
        presetID: String,
        displayName: String,
        fileName: String,
        fileSizeBytes: Int64,
        origin: Origin,
        validatedAt: Date = Date()
    ) {
        self.id = id
        self.presetID = presetID
        self.displayName = displayName
        self.fileName = fileName
        self.fileSizeBytes = fileSizeBytes
        self.origin = origin
        self.validatedAt = validatedAt
    }
}
