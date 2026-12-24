import Foundation

/// Fail-closed monetization eligibility. Licensing rules, prohibited
/// placements, subscription state, privacy/consent and platform restrictions
/// are enforced here and cannot be overridden by debug controls.
public actor AKAdEligibilityManager {
    public init() {}

    public func evaluate(
        placement: AKAdPlacement,
        adType: AKAdType,
        context: AKAdEligibilityContext,
        configuration: AKAdConfiguration,
        providerCapabilities: AKAdProviderCapabilities?
    ) -> AKAdEligibilityDecision {
        // 1. Remote emergency kill switch always wins.
        if configuration.isEmergencyKillSwitchActive {
            return .blocked(.emergencyKillSwitch, "The remote emergency kill switch is active.")
        }

        // 2. Global switch and format switches.
        guard configuration.isEnabled else {
            return .blocked(.featureFlagOff, "Advertising is disabled.")
        }
        if !configuration.isPlacementEnabled(placement) {
            return .blocked(placement.isProhibitedSurface ? .prohibitedSurface : .placementDisabled, "This surface cannot show advertisements.")
        }
        guard placement.allows(adType) else {
            return .blocked(.unsupportedFormat, "\(adType.displayName) is not permitted on \(placement.displayName).")
        }
        guard configuration.isAdTypeEnabled(adType) else {
            return .blocked(.disabled, "\(adType.displayName) advertisements are turned off.")
        }

        // 3. Platform and playback mode restrictions. CarPlay never gets ads,
        // and DJ, Sing, radio and other excluded playback modes never receive
        // audio advertisements (or any ads while active).
        if context.isCarPlayActive || placement == .carPlay {
            return .blocked(.prohibitedSurface, "Advertising is not available in CarPlay.")
        }
        if context.isExcludedPlaybackModeActive {
            return .blocked(.ineligiblePlayback, "Advertising is disabled during \(context.excludedPlaybackModeName ?? "this playback mode").")
        }

        // 4. Subscription state. Unknown subscriptions are not treated as free.
        switch context.subscriptionStatus {
        case .adFreeSubscriber:
            return .blocked(.subscriptionAdFree, "The listener's subscription removes advertisements.")
        case .free, .subscriberWithAds:
            break
        case .unknown:
            return .blocked(.subscriptionAdFree, "Subscription eligibility is unknown.")
        }

        // 5. Apple Music and MusicKit can never be monetized, directly or
        // indirectly — regardless of the current playback implementation.
        if context.isAppleMusicActive
            || context.contentSource.isAppleMusicProtected
            || context.contentSource == .appleMusic
            || context.contentSource == .appleMusicLibrary
            || context.contentSource == .musicKitCatalog {
            return .blocked(.appleMusicProtected, "Apple Music content and access are never monetized with advertisements.")
        }

        // 6. Content licensing. Unknown content is ineligible for every format;
        // UI placements must be identified explicitly as first-party surfaces.
        if context.contentSource == .unknown {
            return .blocked(.unknownContent, "Unknown content eligibility defaults to ineligible.")
        }
        if adType.requiresIndependentlyLicensedContent || placement == .playbackTransition {
            guard context.contentSource.isMonetizable else {
                return .blocked(.contentIneligible, "\(context.contentSource.displayName) content is not independently licensed for advertising.")
            }
        }

        // 7. Consent and privacy. Explicit refusal always blocks. Unknown
        // consent blocks whenever the active provider requires consent.
        if context.consentStatus == .requiredNotGranted {
            return .blocked(.consentMissing, "Consent is required and was not granted.")
        }
        if context.requiresConsentForProvider && context.consentStatus != .granted {
            return .blocked(.consentMissing, "Consent status is not granted for this provider.")
        }

        // 8. Provider capability validation.
        if let providerCapabilities {
            guard providerCapabilities.supportedAdTypes.contains(adType) else {
                return .blocked(.unsupportedFormat, "The active provider does not support \(adType.displayName).")
            }
        }

        return .eligible
    }
}
