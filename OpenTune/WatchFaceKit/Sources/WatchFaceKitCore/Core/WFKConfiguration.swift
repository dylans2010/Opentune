import Foundation

/// Shared constants. Folder names follow Listenify's convention of keeping the
/// `OpenTune` storage folder for compatibility with existing data.
public enum WFKConstants {
    public static let appGroupID = "group.com.opentune.ios"
    public static let storageFolder = "OpenTune/WatchFaces"
    public static let cacheFolder = "WatchFaces"
    public static let appGroupFolder = "WatchFaces"

    public static let designFileExtension = "listenifyface"
    public static let designFormatIdentifier = "com.listenify.watchface.design"
    public static let designMIMEType = "application/vnd.listenify.watchface+json"
    public static let designUTI = "com.listenify.watchface.design"

    public static let nativeFaceExtension = "watchface"
    public static let nativeFaceUTI = "com.apple.watchface"
    /// MIME type Apple documents for hosting a `.watchface` file on a web page.
    public static let nativeFaceMIMEType = "application/vnd.apple.watchface"

    /// WatchFaceKit resource folders inside the app bundle.
    public static let nativeTemplatesFolder = "NativeTemplates"
    public static let templateManifestsFolder = "TemplateManifests"
    public static let templatePreviewsFolder = "TemplatePreviews"
    public static let bundledTemplateManifestResource = "bundled-templates"
    public static let templateCatalogResource = "template-catalog"
    public static let templateCacheFolder = "TemplateCache"
    public static let templateManifestCacheFile = "template-manifest-cache.json"

    /// Listenify template distribution service (Supabase Edge Function).
    public static let templateDistributionFunction = "watch-face-templates"
    public static let templateDistributionAPIVersion = "v1"
    public static let templateDistributionChannel = "production"
    /// How long a downloaded catalog stays fresh before a best-effort refresh.
    public static let templateManifestFreshness: TimeInterval = 15 * 60

    /// Current schema for saved designs and the share envelope.
    public static let schemaVersion = 1
    /// Current schema for the design store document.
    public static let storeSchemaVersion = 1
    /// Current schema for the shared App Group snapshot.
    public static let snapshotSchemaVersion = 1

    /// Import limits. Kept deliberately small: Listenify designs are JSON and
    /// never carry audio or remote resources.
    public static let maxDesignFileBytes = 512 * 1024
    public static let maxNativeFaceBytes = 20 * 1024 * 1024
    public static let maxDesignNameLength = 40
    public static let maxSavedDesigns = 200
    public static let maxComplicationAssignments = 8
    public static let maxEmbeddedArtworkBytes = 256 * 1024

    /// Watch-size artwork preparation.
    public static let artworkMaxPixelSize = 512
    public static let artworkRetinaPixelSize = 480
    public static let paletteSamplePixelSize = 64

    /// Widget kinds owned by WatchFaceKit's complication extension.
    public enum WidgetKind {
        public static let standard = "com.opentune.ios.watch.widgets.watchface"
        public static let configurable = "com.opentune.ios.watch.widgets.watchface.configurable"
        public static let all = [standard, configurable]
    }

    /// WatchConnectivity dictionary keys used by the WFK side channel on the
    /// existing single WCSession.
    public enum ConnectivityKey {
        public static let envelope = "wfk.envelope"
        public static let fileKind = "wfk.file.kind"
        public static let transferID = "wfk.transferID"
        public static let fileName = "wfk.file.name"
        public static let artworkID = "wfk.artwork.id"
        public static let designID = "wfk.design.id"
        public static let templateID = "wfk.template.id"
        public static let templatePresetID = "wfk.template.preset"
        public static let templateName = "wfk.template.name"
        public static let templateSize = "wfk.template.size"
        public static let designFileKind = "wfk.design"
        public static let nativeFaceFileKind = "wfk.nativeface"
        public static let artworkFileKind = "wfk.artwork"
    }

    /// Custom URL scheme paths handled by the watch app.
    public enum DeepLink {
        public static let watchHost = "watch"
        public static let watchFaceMode = "watch-face-mode"
        public static let watchFaceInstall = "watch-face-install"
        public static let watchFaceList = "watch-face-list"
        public static let watchFaceRadio = "watch-face-radio"
        public static let watchFaceStatistics = "watch-face-statistics"
        public static let watchFaceFavorites = "watch-face-favorites"
        public static let watchFaceRecents = "watch-face-recents"
        public static let watchFacePlaylists = "watch-face-playlists"
        public static let watchFaceSearch = "watch-face-search"
        public static let watchFaceLibrary = "watch-face-library"
        public static let watchFaceDownloads = "watch-face-downloads"
        public static let watchFaceDJ = "watch-face-dj"
        public static let watchFaceQueue = "watch-face-queue"
        public static let watchFaceNowPlaying = "watch-face-now-playing"
        public static let watchFaceQuickPicks = "watch-face-quick-picks"
    }
}

/// File names shared with the WidgetKit extension inside the App Group.
public enum WFKSharedArtwork {
    /// Last known current-song artwork, refreshed by the watch app when
    /// playback changes. The extension only reads it; it never downloads.
    public static let currentArtworkFileName = "current-artwork.jpg"
}

/// How Listenify redacts music details in complications.
public enum WFKComplicationPrivacy: String, Codable, CaseIterable, Sendable {
    case showDetails
    case initialsOnly
    case hidden

    public var title: String {
        switch self {
        case .showDetails: return "Show Details"
        case .initialsOnly: return "Initials Only"
        case .hidden: return "Hide Music Details"
        }
    }

    public var detail: String {
        switch self {
        case .showDetails: return "Complications show song and artist names."
        case .initialsOnly: return "Complications show only the first letters of song and artist names."
        case .hidden: return "Complications show Listenify labels without any song, artist or listening data."
        }
    }

    /// Applies redaction to a free-text value. Never returns raw text when
    /// redaction is requested.
    public func redact(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        switch self {
        case .showDetails:
            return trimmed
        case .initialsOnly:
            let words = trimmed.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "/" || $0 == "," })
            let initials = words.prefix(3).compactMap { $0.first.map(String.init) }.joined().uppercased()
            return initials.isEmpty ? "•" : initials
        case .hidden:
            return ""
        }
    }
}

/// Appearance used by the in-app preview.
public enum WFKPreviewAppearance: String, Codable, CaseIterable, Sendable {
    case automatic
    case light
    case dark

    public var title: String {
        switch self {
        case .automatic: return "Match System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
}

/// User preferences for the Create Watch Face feature. Every field here is
/// backed by a real behavior; nothing is stored for appearance alone.
public struct WFKEditorPreferences: Codable, Hashable, Sendable {
    public var automaticArtworkColorExtraction: Bool
    public var syncSavedDesigns: Bool
    public var syncArtworkAssets: Bool
    public var preferOfflineArtwork: Bool
    public var personalizedRecommendations: Bool
    public var complicationPrivacy: WFKComplicationPrivacy
    public var previewAppearance: WFKPreviewAppearance
    public var reducePreviewAnimations: Bool

    public init(
        automaticArtworkColorExtraction: Bool = true,
        syncSavedDesigns: Bool = true,
        syncArtworkAssets: Bool = true,
        preferOfflineArtwork: Bool = false,
        personalizedRecommendations: Bool = true,
        complicationPrivacy: WFKComplicationPrivacy = .showDetails,
        previewAppearance: WFKPreviewAppearance = .automatic,
        reducePreviewAnimations: Bool = false
    ) {
        self.automaticArtworkColorExtraction = automaticArtworkColorExtraction
        self.syncSavedDesigns = syncSavedDesigns
        self.syncArtworkAssets = syncArtworkAssets
        self.preferOfflineArtwork = preferOfflineArtwork
        self.personalizedRecommendations = personalizedRecommendations
        self.complicationPrivacy = complicationPrivacy
        self.previewAppearance = previewAppearance
        self.reducePreviewAnimations = reducePreviewAnimations
    }

    public static let defaults = WFKEditorPreferences()

    private enum CodingKeys: String, CodingKey {
        case automaticArtworkColorExtraction
        case syncSavedDesigns
        case syncArtworkAssets
        case preferOfflineArtwork
        case personalizedRecommendations
        case complicationPrivacy
        case previewAppearance
        case reducePreviewAnimations
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        automaticArtworkColorExtraction = try c.decodeIfPresent(Bool.self, forKey: .automaticArtworkColorExtraction) ?? true
        syncSavedDesigns = try c.decodeIfPresent(Bool.self, forKey: .syncSavedDesigns) ?? true
        syncArtworkAssets = try c.decodeIfPresent(Bool.self, forKey: .syncArtworkAssets) ?? true
        preferOfflineArtwork = try c.decodeIfPresent(Bool.self, forKey: .preferOfflineArtwork) ?? false
        personalizedRecommendations = try c.decodeIfPresent(Bool.self, forKey: .personalizedRecommendations) ?? true
        complicationPrivacy = try c.decodeIfPresent(WFKComplicationPrivacy.self, forKey: .complicationPrivacy) ?? .showDetails
        previewAppearance = try c.decodeIfPresent(WFKPreviewAppearance.self, forKey: .previewAppearance) ?? .automatic
        reducePreviewAnimations = try c.decodeIfPresent(Bool.self, forKey: .reducePreviewAnimations) ?? false
    }
}

/// Persisted configuration document for the feature (preferences + schema).
public struct WFKConfiguration: Codable, Hashable, Sendable {
    public var schemaVersion: Int
    public var preferences: WFKEditorPreferences
    /// Template the user opened last, used to preselect the gallery filter.
    public var lastTemplateID: String?
    /// Favorite presets. Synced to the watch so its Face Mode picker matches.
    public var favoriteTemplateIDs: [String]

    public init(
        schemaVersion: Int = WFKConstants.schemaVersion,
        preferences: WFKEditorPreferences = .defaults,
        lastTemplateID: String? = nil,
        favoriteTemplateIDs: [String] = []
    ) {
        self.schemaVersion = schemaVersion
        self.preferences = preferences
        self.lastTemplateID = lastTemplateID
        self.favoriteTemplateIDs = favoriteTemplateIDs
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, preferences, lastTemplateID, favoriteTemplateIDs
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        preferences = try c.decodeIfPresent(WFKEditorPreferences.self, forKey: .preferences) ?? .defaults
        lastTemplateID = try c.decodeIfPresent(String.self, forKey: .lastTemplateID)
        favoriteTemplateIDs = try c.decodeIfPresent([String].self, forKey: .favoriteTemplateIDs) ?? []
    }

    public mutating func resetPreferences() {
        preferences = .defaults
        lastTemplateID = nil
    }
}

/// Identity and capabilities of an Apple Watch that Listenify can determine
/// through public APIs (WatchConnectivity identity on iPhone, WatchKit on the
/// watch). It never guesses an Always-On Display capability for unknown models.
public struct WFKDeviceProfile: Codable, Hashable, Sendable {
    public var name: String?
    public var modelIdentifier: String?
    public var watchOSVersion: String
    public var appVersion: String?
    public var isPaired: Bool
    public var isReachable: Bool

    public init(
        name: String? = nil,
        modelIdentifier: String? = nil,
        watchOSVersion: String,
        appVersion: String? = nil,
        isPaired: Bool = true,
        isReachable: Bool = false
    ) {
        self.name = name
        self.modelIdentifier = modelIdentifier
        self.watchOSVersion = watchOSVersion
        self.appVersion = appVersion
        self.isPaired = isPaired
        self.isReachable = isReachable
    }

    public var model: WFKWatchModel {
        WFKWatchModel.resolve(identifier: modelIdentifier)
    }

    public var displayName: String {
        if let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        return model == .unknown ? "Apple Watch" : model.displayName
    }

    /// Parses "10.4" or "9.6.1" into a comparable version.
    public var watchOSVersionComponents: WFKVersionComponents {
        WFKVersionComponents(watchOSVersion)
    }

    public var supportsWidgetKitComplications: Bool {
        watchOSVersionComponents.isAtLeast(major: 9, minor: 0)
    }

    public var supportsNativeFaceInstallation: Bool {
        // CLKWatchFaceLibrary.addWatchFace(at:) exists from watchOS 5, and the
        // Listenify watch app starts at watchOS 9. The runtime still checks
        // availability before calling it.
        watchOSVersionComponents.isAtLeast(major: 9, minor: 0)
    }

    /// True only when the watchOS version string parses to a real version.
    public var hasKnownWatchOSVersion: Bool {
        let version = watchOSVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        return !version.isEmpty && version != "—" && WFKVersionComponents(version).major > 0
    }

    public var hasKnownModel: Bool {
        let modelID = modelIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return !modelID.isEmpty && WFKWatchModel.resolve(identifier: modelID) != .unknown
    }

    public var hasKnownIdentity: Bool {
        guard isPaired else { return false }
        let version = watchOSVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        let modelID = modelIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return !version.isEmpty && version != "—" && !modelID.isEmpty
    }
}

/// Small semantic-version parser for watchOS strings.
public struct WFKVersionComponents: Codable, Hashable, Comparable, Sendable {
    public var major: Int
    public var minor: Int
    public var patch: Int

    public init(major: Int, minor: Int = 0, patch: Int = 0) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    public init(_ string: String) {
        let digits = string.split(separator: ".").map { part -> Int in
            let numeric = part.prefix { $0.isNumber }
            return Int(numeric) ?? 0
        }
        major = digits.count > 0 ? digits[0] : 0
        minor = digits.count > 1 ? digits[1] : 0
        patch = digits.count > 2 ? digits[2] : 0
    }

    public var string: String {
        patch > 0 ? "\(major).\(minor).\(patch)" : "\(major).\(minor)"
    }

    public func isAtLeast(major otherMajor: Int, minor otherMinor: Int = 0) -> Bool {
        major > otherMajor || (major == otherMajor && self.minor >= otherMinor)
    }

    public static func < (lhs: WFKVersionComponents, rhs: WFKVersionComponents) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        return lhs.patch < rhs.patch
    }
}
