import Foundation

/// The complete, versioned Audio Experience configuration.
///
/// Decoding is additive: every field is optional on the wire so new releases can add settings
/// without invalidating an existing user's stored preferences.
public struct AEConfiguration: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var isEnabled: Bool
    public var autoOptimize: Bool
    public var profile: AEProcessingProfile
    public var mode: AEProcessingMode
    public var headphoneProfileID: String?
    public var customEQ: [AEEQBand]
    public var immersive: Immersive
    public var adaptive: Adaptive
    public var acoustics: Acoustics
    public var quality: Quality
    public var studio: Studio
    public var intelligence: Intelligence
    public var optimization: Optimization
    public var storage: Storage
    public var hardware: Hardware

    public init(
        schemaVersion: Int = AEConfiguration.currentSchemaVersion,
        isEnabled: Bool = true,
        autoOptimize: Bool = true,
        profile: AEProcessingProfile = .balanced,
        mode: AEProcessingMode = .adaptive,
        headphoneProfileID: String? = nil,
        customEQ: [AEEQBand] = [],
        immersive: Immersive = Immersive(),
        adaptive: Adaptive = Adaptive(),
        acoustics: Acoustics = Acoustics(),
        quality: Quality = Quality(),
        studio: Studio = Studio(),
        intelligence: Intelligence = Intelligence(),
        optimization: Optimization = Optimization(),
        storage: Storage = Storage(),
        hardware: Hardware = Hardware()
    ) {
        self.schemaVersion = schemaVersion
        self.isEnabled = isEnabled
        self.autoOptimize = autoOptimize
        self.profile = profile
        self.mode = mode
        self.headphoneProfileID = headphoneProfileID
        self.customEQ = customEQ
        self.immersive = immersive
        self.adaptive = adaptive
        self.acoustics = acoustics
        self.quality = quality
        self.studio = studio
        self.intelligence = intelligence
        self.optimization = optimization
        self.storage = storage
        self.hardware = hardware
    }

    public static var `default`: AEConfiguration { AEConfiguration() }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, isEnabled, autoOptimize, profile, mode, headphoneProfileID, customEQ
        case immersive, adaptive, acoustics, quality, studio, intelligence, optimization, storage, hardware
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        autoOptimize = try c.decodeIfPresent(Bool.self, forKey: .autoOptimize) ?? true
        profile = try c.decodeIfPresent(AEProcessingProfile.self, forKey: .profile) ?? .balanced
        mode = try c.decodeIfPresent(AEProcessingMode.self, forKey: .mode) ?? .adaptive
        headphoneProfileID = try c.decodeIfPresent(String.self, forKey: .headphoneProfileID)
        customEQ = try c.decodeIfPresent([AEEQBand].self, forKey: .customEQ) ?? []
        immersive = try c.decodeIfPresent(Immersive.self, forKey: .immersive) ?? Immersive()
        adaptive = try c.decodeIfPresent(Adaptive.self, forKey: .adaptive) ?? Adaptive()
        acoustics = try c.decodeIfPresent(Acoustics.self, forKey: .acoustics) ?? Acoustics()
        quality = try c.decodeIfPresent(Quality.self, forKey: .quality) ?? Quality()
        studio = try c.decodeIfPresent(Studio.self, forKey: .studio) ?? Studio()
        intelligence = try c.decodeIfPresent(Intelligence.self, forKey: .intelligence) ?? Intelligence()
        optimization = try c.decodeIfPresent(Optimization.self, forKey: .optimization) ?? Optimization()
        storage = try c.decodeIfPresent(Storage.self, forKey: .storage) ?? Storage()
        hardware = try c.decodeIfPresent(Hardware.self, forKey: .hardware) ?? Hardware()
    }

    // MARK: Immersive

    public struct Immersive: Codable, Sendable, Equatable {
        public var isEnabled = true
        public var stereoImmersive = false
        public var headTracking = false
        public var soundstageWidth = 1.0
        public var spatialIntensity = 0.7
        public var heightIntensity = 0.5
        public var distanceScale = 1.0
        public var vocalAnchor = 0.6
        public var bassAnchor = 0.7
        public var hoaOrder = 2
        public var hrtfProfileID: String?

        public init() {}

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
            stereoImmersive = try c.decodeIfPresent(Bool.self, forKey: .stereoImmersive) ?? false
            headTracking = try c.decodeIfPresent(Bool.self, forKey: .headTracking) ?? false
            soundstageWidth = try c.decodeIfPresent(Double.self, forKey: .soundstageWidth) ?? 1
            spatialIntensity = try c.decodeIfPresent(Double.self, forKey: .spatialIntensity) ?? 0.7
            heightIntensity = try c.decodeIfPresent(Double.self, forKey: .heightIntensity) ?? 0.5
            distanceScale = try c.decodeIfPresent(Double.self, forKey: .distanceScale) ?? 1
            vocalAnchor = try c.decodeIfPresent(Double.self, forKey: .vocalAnchor) ?? 0.6
            bassAnchor = try c.decodeIfPresent(Double.self, forKey: .bassAnchor) ?? 0.7
            hoaOrder = try c.decodeIfPresent(Int.self, forKey: .hoaOrder) ?? 2
            hrtfProfileID = try c.decodeIfPresent(String.self, forKey: .hrtfProfileID)
        }
    }

    // MARK: Adaptive

    public struct Adaptive: Codable, Sendable, Equatable {
        public var isEnabled = true
        public var automaticOutputDetection = true
        public var iso226Compensation = false
        public var dynamicRangeManagement = false
        public var crossfeed = false
        public var crossfeedAmount = 0.3
        public var lowVolumeEnhancement = false
        public var speakerProtection = true
        public var hearingPersonalization = false
        public var audiogramCompensationDB: [Double] = []
        public var environmentPreset: EnvironmentPreset = .balanced
        public var isLinearPhaseEQ = false
        public var eqBands: [AEEQBand] = []
        public var headphoneTargetProfileID: String?

        public enum EnvironmentPreset: String, Codable, Sendable, CaseIterable {
            case quiet
            case balanced
            case commute
            case car

            public var displayName: String {
                switch self {
                case .quiet: "Quiet"
                case .balanced: "Balanced"
                case .commute: "Commute / Noisy"
                case .car: "Car"
                }
            }
        }

        public init() {}

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
            automaticOutputDetection = try c.decodeIfPresent(Bool.self, forKey: .automaticOutputDetection) ?? true
            iso226Compensation = try c.decodeIfPresent(Bool.self, forKey: .iso226Compensation) ?? false
            dynamicRangeManagement = try c.decodeIfPresent(Bool.self, forKey: .dynamicRangeManagement) ?? false
            crossfeed = try c.decodeIfPresent(Bool.self, forKey: .crossfeed) ?? false
            crossfeedAmount = try c.decodeIfPresent(Double.self, forKey: .crossfeedAmount) ?? 0.3
            lowVolumeEnhancement = try c.decodeIfPresent(Bool.self, forKey: .lowVolumeEnhancement) ?? false
            speakerProtection = try c.decodeIfPresent(Bool.self, forKey: .speakerProtection) ?? true
            hearingPersonalization = try c.decodeIfPresent(Bool.self, forKey: .hearingPersonalization) ?? false
            audiogramCompensationDB = try c.decodeIfPresent([Double].self, forKey: .audiogramCompensationDB) ?? []
            environmentPreset = try c.decodeIfPresent(EnvironmentPreset.self, forKey: .environmentPreset) ?? .balanced
            isLinearPhaseEQ = try c.decodeIfPresent(Bool.self, forKey: .isLinearPhaseEQ) ?? false
            eqBands = try c.decodeIfPresent([AEEQBand].self, forKey: .eqBands) ?? []
            headphoneTargetProfileID = try c.decodeIfPresent(String.self, forKey: .headphoneTargetProfileID)
        }
    }

    // MARK: Acoustics

    public struct Acoustics: Codable, Sendable, Equatable {
        public var isEnabled = false
        public var preset: Preset = .original
        public var isConvolutionMode = false
        public var wetLevel = 0.25
        public var preDelayMilliseconds = 20.0
        public var rt60Seconds = 1.4
        public var roomSizeMeters = RoomSize()
        public var vocalClarity = 0.5
        public var customRoom: RoomSize?

        public enum Preset: String, Codable, Sendable, CaseIterable {
            case original
            case studio
            case intimate
            case concert
            case theater
            case arena
            case custom

            public var displayName: String {
                switch self {
                case .original: "Original"
                case .studio: "Studio Reference"
                case .intimate: "Intimate Lounge"
                case .concert: "Concert Hall"
                case .theater: "Acoustic Theater"
                case .arena: "Live Arena"
                case .custom: "Custom Room"
                }
            }
        }

        public struct RoomSize: Codable, Sendable, Equatable {
            public var width = 14.0
            public var depth = 20.0
            public var height = 6.0
            public init() {}
        }

        public init() {}

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
            preset = try c.decodeIfPresent(Preset.self, forKey: .preset) ?? .original
            isConvolutionMode = try c.decodeIfPresent(Bool.self, forKey: .isConvolutionMode) ?? false
            wetLevel = try c.decodeIfPresent(Double.self, forKey: .wetLevel) ?? 0.25
            preDelayMilliseconds = try c.decodeIfPresent(Double.self, forKey: .preDelayMilliseconds) ?? 20
            rt60Seconds = try c.decodeIfPresent(Double.self, forKey: .rt60Seconds) ?? 1.4
            roomSizeMeters = try c.decodeIfPresent(RoomSize.self, forKey: .roomSizeMeters) ?? RoomSize()
            vocalClarity = try c.decodeIfPresent(Double.self, forKey: .vocalClarity) ?? 0.5
            customRoom = try c.decodeIfPresent(RoomSize.self, forKey: .customRoom)
        }
    }

    // MARK: Quality

    public struct Quality: Codable, Sendable, Equatable {
        public var preferOriginalAudio = false
        public var highResolutionPreferred = true
        public var hardwareRateMatch = false
        public var hogMode = false
        public var containerPolicy: ContainerPolicy = .sidecarForLossy
        public var codecProfile: CodecProfile = .balanced
        public var precision: AEDSPConfiguration.Precision = .float64
        public var dither: AEDSPConfiguration.DitherMode = .tpdf
        public var loudnessMode: AEDSPConfiguration.LoudnessMode = .off
        public var targetLUFS = -14.0

        public enum ContainerPolicy: String, Codable, Sendable, CaseIterable {
            case sidecarForLossy
            case never
            case losslessOnly
            case always

            public var displayName: String {
                switch self {
                case .sidecarForLossy: "Sidecar for Lossy Sources"
                case .never: "Never Convert"
                case .losslessOnly: "Lossless Masters Only"
                case .always: "Always Convert on Export"
                }
            }
        }

        public enum CodecProfile: String, Codable, Sendable, CaseIterable {
            case fast
            case balanced
            case archival

            public var displayName: String {
                switch self {
                case .fast: "Fast"
                case .balanced: "Balanced"
                case .archival: "Archival"
                }
            }
        }

        public init() {}

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            preferOriginalAudio = try c.decodeIfPresent(Bool.self, forKey: .preferOriginalAudio) ?? false
            highResolutionPreferred = try c.decodeIfPresent(Bool.self, forKey: .highResolutionPreferred) ?? true
            hardwareRateMatch = try c.decodeIfPresent(Bool.self, forKey: .hardwareRateMatch) ?? false
            hogMode = try c.decodeIfPresent(Bool.self, forKey: .hogMode) ?? false
            containerPolicy = try c.decodeIfPresent(ContainerPolicy.self, forKey: .containerPolicy) ?? .sidecarForLossy
            codecProfile = try c.decodeIfPresent(CodecProfile.self, forKey: .codecProfile) ?? .balanced
            precision = try c.decodeIfPresent(AEDSPConfiguration.Precision.self, forKey: .precision) ?? .float64
            dither = try c.decodeIfPresent(AEDSPConfiguration.DitherMode.self, forKey: .dither) ?? .tpdf
            loudnessMode = try c.decodeIfPresent(AEDSPConfiguration.LoudnessMode.self, forKey: .loudnessMode) ?? .off
            targetLUFS = try c.decodeIfPresent(Double.self, forKey: .targetLUFS) ?? -14
        }
    }

    // MARK: Studio

    public struct Studio: Codable, Sendable, Equatable {
        public var preferNativeStems = true
        public var automaticEstimatedStems = false
        public var backgroundStemProcessing = false
        public var isStemPlaybackEnabled = true
        public var stemModelIdentifier = "opentune.stems.balanced"
        public var stemCacheQuotaBytes: Int64 = 4 * 1024 * 1024 * 1024

        public init() {}

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            preferNativeStems = try c.decodeIfPresent(Bool.self, forKey: .preferNativeStems) ?? true
            automaticEstimatedStems = try c.decodeIfPresent(Bool.self, forKey: .automaticEstimatedStems) ?? false
            backgroundStemProcessing = try c.decodeIfPresent(Bool.self, forKey: .backgroundStemProcessing) ?? false
            isStemPlaybackEnabled = try c.decodeIfPresent(Bool.self, forKey: .isStemPlaybackEnabled) ?? true
            stemModelIdentifier = try c.decodeIfPresent(String.self, forKey: .stemModelIdentifier) ?? "opentune.stems.balanced"
            stemCacheQuotaBytes = try c.decodeIfPresent(Int64.self, forKey: .stemCacheQuotaBytes) ?? 4 * 1024 * 1024 * 1024
        }
    }

    // MARK: Intelligence

    public struct Intelligence: Codable, Sendable, Equatable {
        public var automaticAnalysis = true
        public var beatAnalysis = true
        public var harmonicAnalysis = true
        public var structureAnalysis = true
        public var transitionOptimization = true
        public var shareWithRecommendations = true
        public var shareWithIntelligentShuffle = true

        public init() {}

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            automaticAnalysis = try c.decodeIfPresent(Bool.self, forKey: .automaticAnalysis) ?? true
            beatAnalysis = try c.decodeIfPresent(Bool.self, forKey: .beatAnalysis) ?? true
            harmonicAnalysis = try c.decodeIfPresent(Bool.self, forKey: .harmonicAnalysis) ?? true
            structureAnalysis = try c.decodeIfPresent(Bool.self, forKey: .structureAnalysis) ?? true
            transitionOptimization = try c.decodeIfPresent(Bool.self, forKey: .transitionOptimization) ?? true
            shareWithRecommendations = try c.decodeIfPresent(Bool.self, forKey: .shareWithRecommendations) ?? true
            shareWithIntelligentShuffle = try c.decodeIfPresent(Bool.self, forKey: .shareWithIntelligentShuffle) ?? true
        }
    }

    // MARK: Optimization

    public struct Optimization: Codable, Sendable, Equatable {
        public var isSchedulerEnabled = true
        public var optimizeDownloads = true
        public var lookaheadTracks = 5
        public var backgroundProcessing = true
        public var chargingOnly = false
        public var resourceTier: ResourceTier = .balanced
        public var maximumConcurrentJobs = 2

        public enum ResourceTier: String, Codable, Sendable, CaseIterable {
            case low
            case balanced
            case high

            public var displayName: String {
                switch self {
                case .low: "Low"
                case .balanced: "Balanced"
                case .high: "High"
                }
            }
        }

        public init() {}

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            isSchedulerEnabled = try c.decodeIfPresent(Bool.self, forKey: .isSchedulerEnabled) ?? true
            optimizeDownloads = try c.decodeIfPresent(Bool.self, forKey: .optimizeDownloads) ?? true
            lookaheadTracks = try c.decodeIfPresent(Int.self, forKey: .lookaheadTracks) ?? 5
            backgroundProcessing = try c.decodeIfPresent(Bool.self, forKey: .backgroundProcessing) ?? true
            chargingOnly = try c.decodeIfPresent(Bool.self, forKey: .chargingOnly) ?? false
            resourceTier = try c.decodeIfPresent(ResourceTier.self, forKey: .resourceTier) ?? .balanced
            maximumConcurrentJobs = try c.decodeIfPresent(Int.self, forKey: .maximumConcurrentJobs) ?? 2
        }
    }

    // MARK: Storage

    public struct Storage: Codable, Sendable, Equatable {
        public var cacheQuotaBytes: Int64 = 8 * 1024 * 1024 * 1024
        public var analysisQuotaBytes: Int64 = 2 * 1024 * 1024 * 1024
        public var keepNativeContainers = true

        public init() {}

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            cacheQuotaBytes = try c.decodeIfPresent(Int64.self, forKey: .cacheQuotaBytes) ?? 8 * 1024 * 1024 * 1024
            analysisQuotaBytes = try c.decodeIfPresent(Int64.self, forKey: .analysisQuotaBytes) ?? 2 * 1024 * 1024 * 1024
            keepNativeContainers = try c.decodeIfPresent(Bool.self, forKey: .keepNativeContainers) ?? true
        }
    }

    // MARK: Hardware

    public struct Hardware: Codable, Sendable, Equatable {
        public var isRateMatchingEnabled = false
        public var isHogModeEnabled = false
        public var isHeadTrackingEnabled = false
        public var rememberedProfiles: [String: String] = [:]

        public init() {}

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            isRateMatchingEnabled = try c.decodeIfPresent(Bool.self, forKey: .isRateMatchingEnabled) ?? false
            isHogModeEnabled = try c.decodeIfPresent(Bool.self, forKey: .isHogModeEnabled) ?? false
            isHeadTrackingEnabled = try c.decodeIfPresent(Bool.self, forKey: .isHeadTrackingEnabled) ?? false
            rememberedProfiles = try c.decodeIfPresent([String: String].self, forKey: .rememberedProfiles) ?? [:]
        }
    }

    // MARK: Derived

    public var dspConfiguration: AEDSPConfiguration {
        AEDSPConfiguration(
            precision: quality.precision,
            oversamplingFactor: profile == .powerSaver ? 2 : 4,
            isLinearPhaseEQ: adaptive.isLinearPhaseEQ,
            eqBands: (adaptive.eqBands + customEQ).filter(\.isEnabled),
            limiter: AELimiterConfiguration(),
            isISO226Enabled: adaptive.iso226Compensation,
            isCrossfeedEnabled: adaptive.crossfeed,
            crossfeedAmount: adaptive.crossfeedAmount,
            isDynamicRangeManagementEnabled: adaptive.dynamicRangeManagement,
            isBassEnhancementEnabled: adaptive.lowVolumeEnhancement,
            dither: quality.dither,
            loudnessMode: quality.loudnessMode,
            targetLUFS: quality.targetLUFS,
            headphoneProfileID: humanReadableHeadphoneProfile
        ).sanitized()
    }

    private var humanReadableHeadphoneProfile: String? {
        adaptive.headphoneTargetProfileID
    }
}
