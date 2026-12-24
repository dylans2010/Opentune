#if DEBUG
import Foundation

/// Developer overrides layered on top of production configuration only in
/// debug builds. They can never bypass licensing, privacy, consent or
/// provider policy, and the emergency kill switch always wins.
public struct AKAdDebugOverrides: Codable, Sendable, Equatable {
    public var isEnabled: Bool?
    public var adTypeOverrides: [String: Bool]
    public var frequencyPreset: AKAdFrequencyPreset?
    public var frequencyIntensity: Int?
    public var customRules: AKAdFrequencyRules?
    public var providerPreference: AKAdProviderPreference?

    public init(
        isEnabled: Bool? = nil,
        adTypeOverrides: [String: Bool] = [:],
        frequencyPreset: AKAdFrequencyPreset? = nil,
        frequencyIntensity: Int? = nil,
        customRules: AKAdFrequencyRules? = nil,
        providerPreference: AKAdProviderPreference? = nil
    ) {
        self.isEnabled = isEnabled
        self.adTypeOverrides = adTypeOverrides
        self.frequencyPreset = frequencyPreset
        self.frequencyIntensity = frequencyIntensity
        self.customRules = customRules
        self.providerPreference = providerPreference
    }

    public static let empty = AKAdDebugOverrides()

    public var isEmpty: Bool {
        isEnabled == nil &&
            adTypeOverrides.isEmpty &&
            frequencyPreset == nil &&
            frequencyIntensity == nil &&
            customRules == nil &&
            providerPreference == nil
    }

    public func isAdTypeEnabled(_ type: AKAdType, fallback: Bool) -> Bool {
        adTypeOverrides[type.rawValue] ?? fallback
    }

    /// Applies debug overrides to a copy of the production configuration. It
    /// never changes the kill switch, privacy permissions or provider policy.
    public func applying(to configuration: AKAdConfiguration) -> AKAdConfiguration {
        var copy = configuration
        if let isEnabled {
            copy.isEnabled = isEnabled
        }
        if !adTypeOverrides.isEmpty {
            var types = copy.enabledAdTypes
            for (rawValue, isOn) in adTypeOverrides {
                guard let type = AKAdType(rawValue: rawValue) else { continue }
                if isOn {
                    types.insert(type)
                } else {
                    types.remove(type)
                }
            }
            copy.enabledAdTypes = types
        }
        if let frequencyPreset {
            copy.frequency = copy.frequency.withPreset(frequencyPreset)
        }
        if let frequencyIntensity, copy.frequency.preset == .custom {
            let clamped = min(max(frequencyIntensity, 0), 100)
            copy.frequency.intensity = clamped
            copy.frequency.customRules = AKAdFrequencyCatalog.interpolatedRules(intensity: clamped)
        }
        if copy.frequency.preset == .custom, let customRules {
            copy.frequency.customRules = AKAdFrequencySafety.clamp(customRules)
        }
        if let providerPreference {
            copy.providerPreference = providerPreference
        }
        return copy
    }
}

/// Dedicated debug configuration namespace. Debug values never touch the
/// production advertisement configuration keys.
@MainActor
public final class AKAdDebugConfigurationStore {
    public static let suiteName = "com.Listenify.AdKit.Debug"
    public static let overridesKey = "com.Listenify.AdKit.Debug.overrides.v1"

    private let defaults: UserDefaults
    private let key: String

    public init(defaults: UserDefaults? = nil, key: String = AKAdDebugConfigurationStore.overridesKey) {
        self.defaults = defaults ?? UserDefaults(suiteName: Self.suiteName) ?? .standard
        self.key = key
    }

    public func load() -> AKAdDebugOverrides {
        guard let data = defaults.data(forKey: key) else { return .empty }
        guard let decoded = try? JSONDecoder().decode(AKAdDebugOverrides.self, from: data) else {
            return .empty
        }
        return decoded
    }

    public func save(_ overrides: AKAdDebugOverrides) {
        guard let data = try? JSONEncoder().encode(overrides) else { return }
        defaults.set(data, forKey: key)
    }

    public func clear() {
        defaults.removeObject(forKey: key)
    }

    public func hasStoredOverrides() -> Bool {
        defaults.data(forKey: key) != nil
    }
}

/// Developer test actions exposed by `AKShowsAdsOnAppManangeController`.
/// Every action uses the mock provider or official test identifiers only.
public enum AKAdTestAction: String, CaseIterable, Sendable, Hashable {
    case requestTestNative
    case requestTestBanner
    case playMockAudio
    case requestTestRewarded
    case requestTestInterstitial
    case simulateSponsoredPlaylist
    case simulateLoadingFailure
    case simulateProviderUnavailability
    case simulateNetworkFailure
    case simulateTimeout
    case resetCooldown
    case clearQueue
    case clearCache
    case resetStatistics

    public var title: String {
        switch self {
        case .requestTestNative: return "Request Test Native Advertisement"
        case .requestTestBanner: return "Request Test Banner Advertisement"
        case .playMockAudio: return "Play Mock Audio Advertisement"
        case .requestTestRewarded: return "Request Test Rewarded Advertisement"
        case .requestTestInterstitial: return "Request Test Interstitial Advertisement"
        case .simulateSponsoredPlaylist: return "Simulate Sponsored Playlist"
        case .simulateLoadingFailure: return "Simulate Advertisement Loading Failure"
        case .simulateProviderUnavailability: return "Simulate Provider Unavailability"
        case .simulateNetworkFailure: return "Simulate Network Failure"
        case .simulateTimeout: return "Simulate Advertisement Timeout"
        case .resetCooldown: return "Reset Advertisement Cooldown"
        case .clearQueue: return "Clear Advertisement Queue"
        case .clearCache: return "Clear Advertisement Cache"
        case .resetStatistics: return "Reset Advertisement Statistics"
        }
    }

    public var systemImage: String {
        switch self {
        case .requestTestNative: return "rectangle.on.rectangle"
        case .requestTestBanner: return "rectangle.bottomthird.inset.filled"
        case .playMockAudio: return "waveform"
        case .requestTestRewarded: return "gift"
        case .requestTestInterstitial: return "rectangle.portrait.on.rectangle.portrait"
        case .simulateSponsoredPlaylist: return "music.note.list"
        case .simulateLoadingFailure: return "exclamationmark.triangle"
        case .simulateProviderUnavailability: return "xmark.octagon"
        case .simulateNetworkFailure: return "wifi.slash"
        case .simulateTimeout: return "clock.badge.exclamationmark"
        case .resetCooldown: return "timer"
        case .clearQueue: return "tray.and.arrow.up"
        case .clearCache: return "trash"
        case .resetStatistics: return "chart.bar.xaxis"
        }
    }

    public static let simulatedFailureActions: [AKAdTestAction] = [
        .simulateLoadingFailure,
        .simulateProviderUnavailability,
        .simulateNetworkFailure,
        .simulateTimeout,
    ]
}

/// Result of a developer test action. Messages are fixed-vocabulary or
/// user-facing error descriptions and contain no sensitive identifiers.
public struct AKAdTestOutcome: Sendable {
    public let success: Bool
    public let message: String
    public let response: AKAdResponse?
    public let didPresentFullScreen: Bool

    public init(success: Bool, message: String, response: AKAdResponse? = nil, didPresentFullScreen: Bool = false) {
        self.success = success
        self.message = message
        self.response = response
        self.didPresentFullScreen = didPresentFullScreen
    }
}

/// Complete live view model for the debug management controller.
public struct AKAdManagementSnapshot: Sendable {
    public var isEnabled: Bool
    public var adTypeStates: [AKAdType: Bool]
    public var frequencyPreset: AKAdFrequencyPreset
    public var frequencyIntensity: Int
    public var effectiveRules: AKAdFrequencyRules
    public var customRules: AKAdFrequencyRules
    public var providerPreference: AKAdProviderPreference
    public var activeProvider: AKAdProviderStatus?
    public var providerStatuses: [AKAdProviderStatus]
    public var statistics: AKAdStatisticsSnapshot
    public var session: AKAdSession
    public var eligibilityDecision: AKAdEligibilityDecision
    public var eligibilityContext: AKAdEligibilityContext
    public var suppressionReason: AKAdSuppressionReason?
    public var killSwitchActive: Bool
    public var remoteFlags: [String: Bool]
    public var remoteFrequency: String
    public var remoteProvider: String
    public var debugOverridesActive: Bool
    public var privacySummary: String
    public var timeUntilNextEligibleAd: TimeInterval?
    public var mockSimulation: AKMockAdSimulation

    public var isCustomFrequency: Bool {
        frequencyPreset == .custom
    }
}
#endif
