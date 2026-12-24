import Foundation

public struct AKAdPrivacySnapshot: Codable, Sendable, Equatable {
    public var consentStatus: AKAdConsentStatus
    public var trackingStatus: AKAdTrackingStatus
    public var allowPersonalizedAds: Bool
    public var allowAutomaticTrackingPrompt: Bool

    public init(
        consentStatus: AKAdConsentStatus,
        trackingStatus: AKAdTrackingStatus,
        allowPersonalizedAds: Bool,
        allowAutomaticTrackingPrompt: Bool
    ) {
        self.consentStatus = consentStatus
        self.trackingStatus = trackingStatus
        self.allowPersonalizedAds = allowPersonalizedAds
        self.allowAutomaticTrackingPrompt = allowAutomaticTrackingPrompt
    }
}

/// Coordinates consent and tracking state for AdKit. Privacy state is kept
/// separate from music analytics and never includes listening data.
public actor AKAdPrivacyManager {
    public let consent: AKAdConsentManager
    public let tracking: AKAdTrackingManager
    private var allowPersonalizedAds = false
    private var allowAutomaticTrackingPrompt = false

    public init(consent: AKAdConsentManager = AKAdConsentManager(), tracking: AKAdTrackingManager = AKAdTrackingManager()) {
        self.consent = consent
        self.tracking = tracking
    }

    public func configure(allowPersonalizedAds: Bool, allowAutomaticTrackingPrompt: Bool) async {
        self.allowPersonalizedAds = allowPersonalizedAds
        self.allowAutomaticTrackingPrompt = allowAutomaticTrackingPrompt
        _ = await tracking.refreshStatus()
    }

    public func snapshot() async -> AKAdPrivacySnapshot {
        let consentStatus = await consent.currentStatus()
        let trackingStatus = await tracking.refreshStatus()
        return AKAdPrivacySnapshot(
            consentStatus: consentStatus,
            trackingStatus: trackingStatus,
            allowPersonalizedAds: allowPersonalizedAds,
            allowAutomaticTrackingPrompt: allowAutomaticTrackingPrompt
        )
    }

    @discardableResult
    public func refreshConsent(using provider: (any AKAdProvider)?) async -> AKAdConsentStatus {
        await consent.refresh(using: provider)
    }

    public func updateConsentStatus(_ status: AKAdConsentStatus) async {
        await consent.updateStatus(status)
    }

    public func requestTrackingAuthorizationIfNeeded(advertisingEnabled: Bool) async -> AKAdTrackingStatus {
        await tracking.requestAuthorizationIfAllowed(
            allowPrompt: allowAutomaticTrackingPrompt,
            advertisingEnabled: advertisingEnabled
        )
    }

    /// Effective consent for one eligibility check. A provider that requires
    /// consent never accepts `.unknown` or `.notRequired` as permission.
    public func effectiveConsent(for providerRequiresConsent: Bool) async -> AKAdConsentStatus {
        let raw = await consent.currentStatus()
        if providerRequiresConsent {
            return raw == .notRequired ? .unknown : raw
        }
        switch raw {
        case .requiredNotGranted:
            return .requiredNotGranted
        case .granted:
            return .granted
        case .unknown, .notRequired:
            return .notRequired
        }
    }

    public func summary() async -> String {
        let snapshot = await snapshot()
        return "Consent: \(snapshot.consentStatus.displayName); Tracking: \(snapshot.trackingStatus.displayName); Personalized ads: \(snapshot.allowPersonalizedAds ? "allowed" : "off")"
    }
}
