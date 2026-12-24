import Foundation

/// Frequency presets. Presets are defaults, not hard-coded policy: every
/// preset can be overridden in `AKAdConfiguration.frequencyPresetOverrides`.
public enum AKAdFrequencyPreset: String, Codable, CaseIterable, Sendable, Hashable {
    case disabled
    case minimal
    case low
    case balanced
    case high
    case maximum
    case custom

    public var displayName: String {
        switch self {
        case .disabled: return "Disabled"
        case .minimal: return "Minimal"
        case .low: return "Low"
        case .balanced: return "Balanced"
        case .high: return "High"
        case .maximum: return "Maximum"
        case .custom: return "Custom"
        }
    }

    /// Representative aggressiveness on the 0–100 slider.
    public var defaultIntensity: Int {
        switch self {
        case .disabled: return 0
        case .minimal: return 10
        case .low: return 25
        case .balanced: return 50
        case .high: return 75
        case .maximum: return 100
        case .custom: return 50
        }
    }
}

/// Per-placement or per-format cap.
public struct AKAdPlacementLimit: Codable, Sendable, Equatable {
    public var maximumPerHour: Int
    public var maximumPerDay: Int
    public var minimumIntervalSeconds: TimeInterval

    public init(maximumPerHour: Int, maximumPerDay: Int, minimumIntervalSeconds: TimeInterval) {
        self.maximumPerHour = maximumPerHour
        self.maximumPerDay = maximumPerDay
        self.minimumIntervalSeconds = minimumIntervalSeconds
    }
}

/// Complete rule set evaluated by `AKAdFrequencyController`.
public struct AKAdFrequencyRules: Codable, Sendable, Equatable {
    public var isEnabled: Bool
    public var minimumIntervalSeconds: TimeInterval
    public var minimumSongsBetweenAudioAds: Int
    public var maximumAdsPerSession: Int
    public var maximumAdsPerHour: Int
    public var maximumAdsPerDay: Int
    public var nativeAdSpacing: Int
    public var sponsoredContentFrequency: Int
    public var probability: Double
    public var launchGracePeriodSeconds: TimeInterval
    public var cooldownSeconds: TimeInterval
    /// Maximum back-to-back ads. 0 means two ads can never be consecutive.
    public var consecutiveAdLimit: Int
    public var perPlacementLimits: [String: AKAdPlacementLimit]
    public var perAdTypeLimits: [String: AKAdPlacementLimit]

    public init(
        isEnabled: Bool = true,
        minimumIntervalSeconds: TimeInterval = 600,
        minimumSongsBetweenAudioAds: Int = 5,
        maximumAdsPerSession: Int = 8,
        maximumAdsPerHour: Int = 4,
        maximumAdsPerDay: Int = 16,
        nativeAdSpacing: Int = 5,
        sponsoredContentFrequency: Int = 8,
        probability: Double = 0.5,
        launchGracePeriodSeconds: TimeInterval = 60,
        cooldownSeconds: TimeInterval = 600,
        consecutiveAdLimit: Int = 0,
        perPlacementLimits: [String: AKAdPlacementLimit] = [:],
        perAdTypeLimits: [String: AKAdPlacementLimit] = [:]
    ) {
        self.isEnabled = isEnabled
        self.minimumIntervalSeconds = minimumIntervalSeconds
        self.minimumSongsBetweenAudioAds = minimumSongsBetweenAudioAds
        self.maximumAdsPerSession = maximumAdsPerSession
        self.maximumAdsPerHour = maximumAdsPerHour
        self.maximumAdsPerDay = maximumAdsPerDay
        self.nativeAdSpacing = nativeAdSpacing
        self.sponsoredContentFrequency = sponsoredContentFrequency
        self.probability = probability
        self.launchGracePeriodSeconds = launchGracePeriodSeconds
        self.cooldownSeconds = cooldownSeconds
        self.consecutiveAdLimit = consecutiveAdLimit
        self.perPlacementLimits = perPlacementLimits
        self.perAdTypeLimits = perAdTypeLimits
    }

    public static let disabled = AKAdFrequencyRules(
        isEnabled: false,
        minimumIntervalSeconds: .greatestFiniteMagnitude,
        minimumSongsBetweenAudioAds: .max,
        maximumAdsPerSession: 0,
        maximumAdsPerHour: 0,
        maximumAdsPerDay: 0,
        nativeAdSpacing: .max,
        sponsoredContentFrequency: .max,
        probability: 0,
        launchGracePeriodSeconds: .greatestFiniteMagnitude,
        cooldownSeconds: .greatestFiniteMagnitude,
        consecutiveAdLimit: 0
    )
}

/// Hard safety ceilings. No preset, custom value, debug override or slider
/// position can exceed these limits. Provider restrictions, consent,
/// licensing and platform policy are checked separately and always win.
public enum AKAdFrequencySafety {
    public static let maximumAdsPerHourHardCap = 12
    public static let maximumAdsPerSessionHardCap = 30
    public static let maximumAdsPerDayHardCap = 60
    public static let minimumIntervalHardFloorSeconds: TimeInterval = 30
    public static let minimumCooldownHardFloorSeconds: TimeInterval = 15
    public static let maximumProbabilityHardCap = 0.95

    public static func clamp(_ rules: AKAdFrequencyRules) -> AKAdFrequencyRules {
        guard rules.isEnabled else { return .disabled }
        var clamped = rules
        clamped.maximumAdsPerSession = min(max(0, rules.maximumAdsPerSession), maximumAdsPerSessionHardCap)
        clamped.maximumAdsPerHour = min(max(0, rules.maximumAdsPerHour), maximumAdsPerHourHardCap)
        clamped.maximumAdsPerDay = min(max(0, rules.maximumAdsPerDay), maximumAdsPerDayHardCap)
        clamped.minimumIntervalSeconds = max(rules.minimumIntervalSeconds, minimumIntervalHardFloorSeconds)
        clamped.cooldownSeconds = max(rules.cooldownSeconds, minimumCooldownHardFloorSeconds)
        clamped.probability = min(max(0, rules.probability), maximumProbabilityHardCap)
        clamped.minimumSongsBetweenAudioAds = max(0, rules.minimumSongsBetweenAudioAds)
        clamped.nativeAdSpacing = max(0, rules.nativeAdSpacing)
        clamped.sponsoredContentFrequency = max(0, rules.sponsoredContentFrequency)
        clamped.launchGracePeriodSeconds = max(0, rules.launchGracePeriodSeconds)
        clamped.consecutiveAdLimit = min(max(0, rules.consecutiveAdLimit), 2)
        return clamped
    }
}

/// Default preset catalogue. Configurations may override any preset.
public enum AKAdFrequencyCatalog {
    public static func defaultRules(for preset: AKAdFrequencyPreset) -> AKAdFrequencyRules {
        switch preset {
        case .disabled:
            return .disabled
        case .minimal:
            return AKAdFrequencyRules(
                isEnabled: true,
                minimumIntervalSeconds: 1800,
                minimumSongsBetweenAudioAds: 12,
                maximumAdsPerSession: 2,
                maximumAdsPerHour: 1,
                maximumAdsPerDay: 4,
                nativeAdSpacing: 12,
                sponsoredContentFrequency: 20,
                probability: 0.15,
                launchGracePeriodSeconds: 120,
                cooldownSeconds: 1800,
                consecutiveAdLimit: 0,
                perPlacementLimits: defaultPlacementLimits(maxPerHour: 1, maxPerDay: 2, minimumInterval: 1800)
            )
        case .low:
            return AKAdFrequencyRules(
                isEnabled: true,
                minimumIntervalSeconds: 1200,
                minimumSongsBetweenAudioAds: 8,
                maximumAdsPerSession: 4,
                maximumAdsPerHour: 2,
                maximumAdsPerDay: 8,
                nativeAdSpacing: 8,
                sponsoredContentFrequency: 12,
                probability: 0.3,
                launchGracePeriodSeconds: 90,
                cooldownSeconds: 900,
                consecutiveAdLimit: 0,
                perPlacementLimits: defaultPlacementLimits(maxPerHour: 1, maxPerDay: 4, minimumInterval: 900)
            )
        case .balanced:
            return AKAdFrequencyRules(
                isEnabled: true,
                minimumIntervalSeconds: 600,
                minimumSongsBetweenAudioAds: 5,
                maximumAdsPerSession: 8,
                maximumAdsPerHour: 4,
                maximumAdsPerDay: 16,
                nativeAdSpacing: 5,
                sponsoredContentFrequency: 8,
                probability: 0.5,
                launchGracePeriodSeconds: 60,
                cooldownSeconds: 600,
                consecutiveAdLimit: 0,
                perPlacementLimits: defaultPlacementLimits(maxPerHour: 2, maxPerDay: 8, minimumInterval: 300)
            )
        case .high:
            return AKAdFrequencyRules(
                isEnabled: true,
                minimumIntervalSeconds: 300,
                minimumSongsBetweenAudioAds: 3,
                maximumAdsPerSession: 14,
                maximumAdsPerHour: 7,
                maximumAdsPerDay: 28,
                nativeAdSpacing: 3,
                sponsoredContentFrequency: 5,
                probability: 0.75,
                launchGracePeriodSeconds: 30,
                cooldownSeconds: 300,
                consecutiveAdLimit: 1,
                perPlacementLimits: defaultPlacementLimits(maxPerHour: 4, maxPerDay: 16, minimumInterval: 120)
            )
        case .maximum:
            return AKAdFrequencyRules(
                isEnabled: true,
                minimumIntervalSeconds: 120,
                minimumSongsBetweenAudioAds: 1,
                maximumAdsPerSession: 30,
                maximumAdsPerHour: 12,
                maximumAdsPerDay: 60,
                nativeAdSpacing: 1,
                sponsoredContentFrequency: 2,
                probability: 0.95,
                launchGracePeriodSeconds: 15,
                cooldownSeconds: 120,
                consecutiveAdLimit: 2,
                perPlacementLimits: defaultPlacementLimits(maxPerHour: 8, maxPerDay: 40, minimumInterval: 60)
            )
        case .custom:
            return defaultRules(for: .balanced)
        }
    }

    /// Smoothly maps the 0–100 aggressiveness slider onto a rule set.
    public static func interpolatedRules(intensity: Int) -> AKAdFrequencyRules {
        let value = min(max(intensity, 0), 100)
        if value == 0 { return .disabled }
        let t = Double(value) / 100.0
        func lerp(_ low: Double, _ high: Double) -> Double {
            low + (high - low) * t
        }
        let minimumInterval = lerp(3600, 120)
        let songs = Int(lerp(15, 1).rounded())
        let session = Int(lerp(1, 30).rounded())
        let hour = Int(lerp(1, 12).rounded())
        let day = Int(lerp(2, 60).rounded())
        let nativeSpacing = Int(lerp(15, 1).rounded())
        let sponsored = Int(lerp(25, 2).rounded())
        let probability = min(max(lerp(0.05, 0.95), 0.01), AKAdFrequencySafety.maximumProbabilityHardCap)
        let grace = lerp(300, 15)
        let cooldown = lerp(3600, 120)
        let consecutive = value >= 85 ? 2 : (value >= 70 ? 1 : 0)
        return AKAdFrequencyRules(
            isEnabled: true,
            minimumIntervalSeconds: minimumInterval,
            minimumSongsBetweenAudioAds: songs,
            maximumAdsPerSession: session,
            maximumAdsPerHour: hour,
            maximumAdsPerDay: day,
            nativeAdSpacing: nativeSpacing,
            sponsoredContentFrequency: sponsored,
            probability: probability,
            launchGracePeriodSeconds: grace,
            cooldownSeconds: cooldown,
            consecutiveAdLimit: consecutive,
            perPlacementLimits: defaultPlacementLimits(
                maxPerHour: max(1, hour / 2),
                maxPerDay: max(1, day / 2),
                minimumInterval: max(AKAdFrequencySafety.minimumIntervalHardFloorSeconds, minimumInterval / 2)
            )
        )
    }

    public static func defaultPlacementLimits(
        maxPerHour: Int,
        maxPerDay: Int,
        minimumInterval: TimeInterval
    ) -> [String: AKAdPlacementLimit] {
        var limits: [String: AKAdPlacementLimit] = [:]
        for placement in AKAdPlacement.allCases where !placement.isProhibitedSurface {
            limits[placement.rawValue] = AKAdPlacementLimit(
                maximumPerHour: maxPerHour,
                maximumPerDay: maxPerDay,
                minimumIntervalSeconds: minimumInterval
            )
        }
        return limits
    }
}

/// Frequency selection, slider intensity and custom rules.
public struct AKAdFrequencyConfiguration: Codable, Sendable, Equatable {
    public var preset: AKAdFrequencyPreset
    /// Advertisement aggressiveness, 0–100. This is not a guaranteed share
    /// of ads shown; it scales the scheduling rules.
    public var intensity: Int
    public var customRules: AKAdFrequencyRules
    public var presetOverrides: [String: AKAdFrequencyRules]

    public init(
        preset: AKAdFrequencyPreset = .disabled,
        intensity: Int? = nil,
        customRules: AKAdFrequencyRules? = nil,
        presetOverrides: [String: AKAdFrequencyRules] = [:]
    ) {
        self.preset = preset
        self.intensity = intensity ?? preset.defaultIntensity
        self.customRules = customRules ?? AKAdFrequencyCatalog.interpolatedRules(intensity: intensity ?? preset.defaultIntensity)
        self.presetOverrides = presetOverrides
    }

    public func resolvedRules() -> AKAdFrequencyRules {
        switch preset {
        case .disabled:
            return .disabled
        case .custom:
            return AKAdFrequencySafety.clamp(customRules)
        default:
            let base = presetOverrides[preset.rawValue] ?? AKAdFrequencyCatalog.defaultRules(for: preset)
            return AKAdFrequencySafety.clamp(base)
        }
    }

    /// Returns a configuration switched to Custom with rules scaled from the
    /// slider value.
    public func withIntensity(_ value: Int) -> AKAdFrequencyConfiguration {
        let clamped = min(max(value, 0), 100)
        var copy = self
        copy.preset = .custom
        copy.intensity = clamped
        copy.customRules = AKAdFrequencyCatalog.interpolatedRules(intensity: clamped)
        return copy
    }

    public func withPreset(_ newPreset: AKAdFrequencyPreset) -> AKAdFrequencyConfiguration {
        var copy = self
        copy.preset = newPreset
        copy.intensity = newPreset == .custom ? copy.intensity : newPreset.defaultIntensity
        if newPreset == .custom, copy.customRules.isEnabled == false {
            copy.customRules = AKAdFrequencyCatalog.interpolatedRules(intensity: copy.intensity)
        }
        return copy
    }
}

/// Google Mobile Ads unit identifiers. Test identifiers are Google's official
/// demo identifiers; production identifiers come from build configuration.
public struct AKAdUnitIdentifiers: Codable, Sendable, Equatable {
    public var applicationID: String
    public var native: String
    public var banner: String
    public var rewarded: String
    public var interstitial: String

    public init(applicationID: String, native: String, banner: String, rewarded: String, interstitial: String) {
        self.applicationID = applicationID
        self.native = native
        self.banner = banner
        self.rewarded = rewarded
        self.interstitial = interstitial
    }

    /// Official Google demo identifiers for iOS.
    public static let googleTest = AKAdUnitIdentifiers(
        applicationID: "ca-app-pub-3940256099942544~1458002511",
        native: "ca-app-pub-3940256099942544/3986624511",
        banner: "ca-app-pub-3940256099942544/2435281174",
        rewarded: "ca-app-pub-3940256099942544/1712485313",
        interstitial: "ca-app-pub-3940256099942544/4411468910"
    )

    public static let empty = AKAdUnitIdentifiers(applicationID: "", native: "", banner: "", rewarded: "", interstitial: "")

    public var isEmpty: Bool {
        applicationID.isEmpty || native.isEmpty || banner.isEmpty || rewarded.isEmpty || interstitial.isEmpty
    }

    public func unitID(for type: AKAdType) -> String? {
        switch type {
        case .native, .sponsoredPlaylist, .sponsoredRecommendation:
            return native.isEmpty ? nil : native
        case .banner:
            return banner.isEmpty ? nil : banner
        case .rewarded:
            return rewarded.isEmpty ? nil : rewarded
        case .interstitial:
            return interstitial.isEmpty ? nil : interstitial
        default:
            return nil
        }
    }
}

/// Provider-level configuration passed to adapters.
public struct AKAdProviderConfiguration: Codable, Sendable, Equatable {
    public var environment: AKAdEnvironment
    public var isTestMode: Bool
    public var adUnitIdentifiers: AKAdUnitIdentifiers
    public var requestTimeoutSeconds: TimeInterval
    public var allowPersonalizedAds: Bool
    public var listenifyAdsEndpoint: URL?
    public var listenifyAdsAPIKey: String?

    public init(
        environment: AKAdEnvironment = .production,
        isTestMode: Bool = true,
        adUnitIdentifiers: AKAdUnitIdentifiers = .empty,
        requestTimeoutSeconds: TimeInterval = 12,
        allowPersonalizedAds: Bool = false,
        listenifyAdsEndpoint: URL? = nil,
        listenifyAdsAPIKey: String? = nil
    ) {
        self.environment = environment
        self.isTestMode = isTestMode
        self.adUnitIdentifiers = adUnitIdentifiers
        self.requestTimeoutSeconds = requestTimeoutSeconds
        self.allowPersonalizedAds = allowPersonalizedAds
        self.listenifyAdsEndpoint = listenifyAdsEndpoint
        self.listenifyAdsAPIKey = listenifyAdsAPIKey
    }
}

/// The AdKit configuration. Production defaults are disabled: advertising
/// stays off until flags, consent, eligibility and provider readiness are
/// verified.
public struct AKAdConfiguration: Codable, Sendable, Equatable {
    public var environment: AKAdEnvironment
    public var isEnabled: Bool
    public var enabledAdTypes: Set<AKAdType>
    public var disabledPlacements: Set<AKAdPlacement>
    public var frequency: AKAdFrequencyConfiguration
    public var providerPreference: AKAdProviderPreference
    public var isEmergencyKillSwitchActive: Bool
    public var allowPersonalizedAds: Bool
    public var allowAutomaticTrackingPrompt: Bool
    public var maximumCachedAds: Int
    public var adExpirationSeconds: TimeInterval
    public var requestTimeoutSeconds: TimeInterval
    public var audioAdNormalizedVolume: Float
    public var audioAdTimeoutSeconds: TimeInterval
    public var adUnitIdentifiers: AKAdUnitIdentifiers
    public var listenifyAdsEndpoint: URL?
    public var listenifyAdsAPIKey: String?
    public var testMode: Bool

    public init(
        environment: AKAdEnvironment = .production,
        isEnabled: Bool = false,
        enabledAdTypes: Set<AKAdType> = [],
        disabledPlacements: Set<AKAdPlacement> = [],
        frequency: AKAdFrequencyConfiguration = AKAdFrequencyConfiguration(),
        providerPreference: AKAdProviderPreference = .automatic,
        isEmergencyKillSwitchActive: Bool = false,
        allowPersonalizedAds: Bool = false,
        allowAutomaticTrackingPrompt: Bool = false,
        maximumCachedAds: Int = 4,
        adExpirationSeconds: TimeInterval = 3600,
        requestTimeoutSeconds: TimeInterval = 12,
        audioAdNormalizedVolume: Float = 0.85,
        audioAdTimeoutSeconds: TimeInterval = 15,
        adUnitIdentifiers: AKAdUnitIdentifiers = .empty,
        listenifyAdsEndpoint: URL? = nil,
        listenifyAdsAPIKey: String? = nil,
        testMode: Bool = true
    ) {
        self.environment = environment
        self.isEnabled = isEnabled
        self.enabledAdTypes = enabledAdTypes
        self.disabledPlacements = disabledPlacements
        self.frequency = frequency
        self.providerPreference = providerPreference
        self.isEmergencyKillSwitchActive = isEmergencyKillSwitchActive
        self.allowPersonalizedAds = allowPersonalizedAds
        self.allowAutomaticTrackingPrompt = allowAutomaticTrackingPrompt
        self.maximumCachedAds = max(0, min(maximumCachedAds, 8))
        self.adExpirationSeconds = max(60, adExpirationSeconds)
        self.requestTimeoutSeconds = max(1, requestTimeoutSeconds)
        self.audioAdNormalizedVolume = min(max(audioAdNormalizedVolume, 0), 1)
        self.audioAdTimeoutSeconds = max(2, audioAdTimeoutSeconds)
        self.adUnitIdentifiers = adUnitIdentifiers
        self.listenifyAdsEndpoint = listenifyAdsEndpoint
        self.listenifyAdsAPIKey = listenifyAdsAPIKey
        self.testMode = testMode
    }

    /// Production default: everything off. Ads require explicit verified
    /// configuration, consent, licensing eligibility and provider readiness.
    public static func productionDefault(environment: AKAdEnvironment = .production) -> AKAdConfiguration {
        AKAdConfiguration(
            environment: environment,
            isEnabled: false,
            enabledAdTypes: [],
            frequency: AKAdFrequencyConfiguration(preset: .disabled),
            providerPreference: .automatic,
            isEmergencyKillSwitchActive: false,
            allowPersonalizedAds: false,
            allowAutomaticTrackingPrompt: false,
            adUnitIdentifiers: .empty,
            testMode: environment != .production
        )
    }

    public func isAdTypeEnabled(_ type: AKAdType) -> Bool {
        isEnabled && enabledAdTypes.contains(type)
    }

    public func isPlacementEnabled(_ placement: AKAdPlacement) -> Bool {
        guard !placement.isProhibitedSurface else { return false }
        return !disabledPlacements.contains(placement)
    }

    public func providerConfiguration() -> AKAdProviderConfiguration {
        AKAdProviderConfiguration(
            environment: environment,
            isTestMode: testMode || !environment.isProduction,
            adUnitIdentifiers: adUnitIdentifiers,
            requestTimeoutSeconds: requestTimeoutSeconds,
            allowPersonalizedAds: allowPersonalizedAds,
            listenifyAdsEndpoint: listenifyAdsEndpoint,
            listenifyAdsAPIKey: listenifyAdsAPIKey
        )
    }

    /// Applies remote feature flags on top of a base configuration. Feature
    /// flags already carry production defaults; the kill switch always wins.
    public func applying(featureFlags flags: AKFeatureFlagSnapshot) -> AKAdConfiguration {
        var copy = self
        copy.isEnabled = flags.isEnabled
        copy.enabledAdTypes = flags.enabledAdTypes
        copy.frequency = copy.frequency.withPreset(flags.frequencyPreset)
        copy.providerPreference = flags.providerPreference
        copy.isEmergencyKillSwitchActive = flags.emergencyKillSwitch || isEmergencyKillSwitchActive
        return copy
    }
}

/// Feature flag values consumed by AdKit. The host app maps its own flag
/// infrastructure onto this snapshot so AdKit stays independent of it.
public struct AKFeatureFlagSnapshot: Codable, Sendable, Equatable {
    public var isEnabled: Bool
    public var nativeAdsEnabled: Bool
    public var bannerAdsEnabled: Bool
    public var audioAdsEnabled: Bool
    public var videoAdsEnabled: Bool
    public var rewardedAdsEnabled: Bool
    public var sponsoredContentEnabled: Bool
    public var interstitialAdsEnabled: Bool
    public var frequencyPreset: AKAdFrequencyPreset
    public var providerPreference: AKAdProviderPreference
    public var emergencyKillSwitch: Bool

    public init(
        isEnabled: Bool = false,
        nativeAdsEnabled: Bool = false,
        bannerAdsEnabled: Bool = false,
        audioAdsEnabled: Bool = false,
        videoAdsEnabled: Bool = false,
        rewardedAdsEnabled: Bool = false,
        sponsoredContentEnabled: Bool = false,
        interstitialAdsEnabled: Bool = false,
        frequencyPreset: AKAdFrequencyPreset = .disabled,
        providerPreference: AKAdProviderPreference = .automatic,
        emergencyKillSwitch: Bool = false
    ) {
        self.isEnabled = isEnabled
        self.nativeAdsEnabled = nativeAdsEnabled
        self.bannerAdsEnabled = bannerAdsEnabled
        self.audioAdsEnabled = audioAdsEnabled
        self.videoAdsEnabled = videoAdsEnabled
        self.rewardedAdsEnabled = rewardedAdsEnabled
        self.sponsoredContentEnabled = sponsoredContentEnabled
        self.interstitialAdsEnabled = interstitialAdsEnabled
        self.frequencyPreset = frequencyPreset
        self.providerPreference = providerPreference
        self.emergencyKillSwitch = emergencyKillSwitch
    }

    public static let productionDefault = AKFeatureFlagSnapshot()

    public var enabledAdTypes: Set<AKAdType> {
        guard isEnabled else { return [] }
        var types: Set<AKAdType> = []
        if nativeAdsEnabled { types.insert(.native) }
        if bannerAdsEnabled { types.insert(.banner) }
        if audioAdsEnabled { types.insert(.audio) }
        if videoAdsEnabled { types.insert(.video) }
        if rewardedAdsEnabled { types.insert(.rewarded) }
        if sponsoredContentEnabled {
            types.insert(.sponsoredPlaylist)
            types.insert(.sponsoredRecommendation)
        }
        if interstitialAdsEnabled { types.insert(.interstitial) }
        return types
    }

    public static let flagIdentifiers: [String] = [
        "com.Listenify.AdKit.isEnabled",
        "com.Listenify.AdKit.nativeAds.isEnabled",
        "com.Listenify.AdKit.bannerAds.isEnabled",
        "com.Listenify.AdKit.audioAds.isEnabled",
        "com.Listenify.AdKit.videoAds.isEnabled",
        "com.Listenify.AdKit.rewardedAds.isEnabled",
        "com.Listenify.AdKit.sponsoredContent.isEnabled",
        "com.Listenify.AdKit.interstitialAds.isEnabled",
        "com.Listenify.AdKit.emergencyKillSwitch.isEnabled",
    ]

    public static let configurationIdentifiers: [String] = [
        "com.Listenify.AdKit.frequency",
        "com.Listenify.AdKit.provider",
    ]
}
