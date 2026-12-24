import Foundation

/// Every failure mode in AdKit. Advertising failures are never fatal: Listenify
/// continues normal playback and browsing when an ad cannot be delivered.
public enum AKAdError: Error, LocalizedError, Codable, Sendable, Equatable {
    case advertisingDisabled
    case emergencyKillSwitchActive
    case unsupportedAdType(AKAdType)
    case unsupportedPlacement(AKAdPlacement)
    case prohibitedPlacement(AKAdPlacement)
    case placementNotAllowed(AKAdPlacement, AKAdType)
    case adTypeDisabled(AKAdType)
    case contentIneligible(AKAdContentSource)
    case appleMusicProtected
    case subscriptionAdFree
    case consentRequired
    case consentNotGranted
    case trackingDenied
    case frequencyCapped(String)
    case cooldownActive(TimeInterval)
    case launchGracePeriod(TimeInterval)
    case consecutiveAdLimit
    case notAtTrackBoundary
    case playbackContextExcluded(String)
    case providerUnavailable(String)
    case providerNotInitialized(String)
    case providerDoesNotSupportFormat(String, AKAdType)
    case configurationInvalid(String)
    case timeout
    case networkUnavailable
    case loadFailed(String)
    case cancelled
    case expired
    case queueEmpty
    case presentationFailed(String)
    case playbackFailed(String)
    case debugOnly

    public var errorDescription: String? {
        switch self {
        case .advertisingDisabled:
            return "Advertising is disabled."
        case .emergencyKillSwitchActive:
            return "Advertising is stopped by the remote emergency kill switch."
        case .unsupportedAdType(let type):
            return "\(type.displayName) advertisements are not supported."
        case .unsupportedPlacement(let placement):
            return "The \(placement.displayName) placement is not supported."
        case .prohibitedPlacement(let placement):
            return "Advertising is not permitted on \(placement.displayName)."
        case .placementNotAllowed(let placement, let type):
            return "\(type.displayName) advertisements are not allowed on \(placement.displayName)."
        case .adTypeDisabled(let type):
            return "\(type.displayName) advertisements are turned off."
        case .contentIneligible(let source):
            return "Content from \(source.displayName) cannot be monetized with advertisements."
        case .appleMusicProtected:
            return "Apple Music access cannot be monetized with advertisements."
        case .subscriptionAdFree:
            return "The listener's subscription removes advertisements."
        case .consentRequired, .consentNotGranted:
            return "Advertising consent has not been granted."
        case .trackingDenied:
            return "Tracking authorization was not granted."
        case .frequencyCapped(let reason):
            return "Advertisement frequency limit reached: \(reason)."
        case .cooldownActive(let remaining):
            return "Advertisement cooldown is active for \(Int(remaining.rounded())) more seconds."
        case .launchGracePeriod(let remaining):
            return "The application launch grace period is active for \(Int(remaining.rounded())) more seconds."
        case .consecutiveAdLimit:
            return "Consecutive advertisement limit reached."
        case .notAtTrackBoundary:
            return "Audio advertisements can only play at a track boundary."
        case .playbackContextExcluded(let reason):
            return "Audio advertisements are not available in this playback mode: \(reason)."
        case .providerUnavailable(let provider):
            return "Advertisement provider is unavailable: \(provider)."
        case .providerNotInitialized(let provider):
            return "Advertisement provider is not initialized: \(provider)."
        case .providerDoesNotSupportFormat(let provider, let type):
            return "\(provider) does not support \(type.displayName) advertisements."
        case .configurationInvalid(let reason):
            return "Advertisement configuration is invalid: \(reason)."
        case .timeout:
            return "The advertisement request timed out."
        case .networkUnavailable:
            return "The network is unavailable."
        case .loadFailed(let reason):
            return "The advertisement failed to load: \(reason)."
        case .cancelled:
            return "The advertisement request was cancelled."
        case .expired:
            return "The advertisement has expired."
        case .queueEmpty:
            return "No preloaded advertisement is available."
        case .presentationFailed(let reason):
            return "The advertisement could not be presented: \(reason)."
        case .playbackFailed(let reason):
            return "The advertisement could not be played: \(reason)."
        case .debugOnly:
            return "This action is only available in debug builds."
        }
    }

    /// Maps an error to the suppression reason shown in diagnostics.
    public var suppressionReason: AKAdSuppressionReason {
        switch self {
        case .advertisingDisabled, .adTypeDisabled:
            return .disabled
        case .emergencyKillSwitchActive:
            return .emergencyKillSwitch
        case .appleMusicProtected:
            return .appleMusicProtected
        case .contentIneligible(let source):
            return source == .unknown ? .unknownContent : .contentIneligible
        case .subscriptionAdFree:
            return .subscriptionAdFree
        case .consentRequired, .consentNotGranted:
            return .consentMissing
        case .trackingDenied:
            return .trackingDenied
        case .prohibitedPlacement:
            return .prohibitedSurface
        case .unsupportedAdType, .unsupportedPlacement, .placementNotAllowed, .providerDoesNotSupportFormat:
            return .unsupportedFormat
        case .frequencyCapped, .cooldownActive, .consecutiveAdLimit:
            return .frequencyLimit
        case .launchGracePeriod:
            return .launchGracePeriod
        case .notAtTrackBoundary, .playbackContextExcluded:
            return .ineligiblePlayback
        case .providerUnavailable, .providerNotInitialized, .configurationInvalid:
            return .providerUnavailable
        case .loadFailed, .timeout, .networkUnavailable:
            return .loadFailed
        case .cancelled, .expired, .queueEmpty, .presentationFailed, .playbackFailed, .debugOnly:
            return .ineligible
        }
    }
}

/// A concise, stable reason why an advertisement was suppressed.
public enum AKAdSuppressionReason: String, Codable, CaseIterable, Sendable, Hashable {
    case disabled
    case featureFlagOff
    case emergencyKillSwitch
    case subscriptionAdFree
    case consentMissing
    case trackingDenied
    case contentIneligible
    case appleMusicProtected
    case unknownContent
    case prohibitedSurface
    case placementDisabled
    case unsupportedFormat
    case frequencyDisabled
    case frequencyLimit
    case cooldown
    case launchGracePeriod
    case consecutiveLimit
    case ineligiblePlayback
    case providerUnavailable
    case loadFailed
    case ineligible

    public var displayName: String {
        switch self {
        case .disabled: return "Advertising disabled"
        case .featureFlagOff: return "Remote feature flag off"
        case .emergencyKillSwitch: return "Remote emergency kill switch"
        case .subscriptionAdFree: return "Ad-free subscription"
        case .consentMissing: return "Consent required"
        case .trackingDenied: return "Tracking not authorized"
        case .contentIneligible: return "Content not eligible"
        case .appleMusicProtected: return "Apple Music protected"
        case .unknownContent: return "Unknown content eligibility"
        case .prohibitedSurface: return "Prohibited surface"
        case .placementDisabled: return "Placement disabled"
        case .unsupportedFormat: return "Unsupported format"
        case .frequencyDisabled: return "Frequency disabled"
        case .frequencyLimit: return "Frequency limit"
        case .cooldown: return "Cooldown active"
        case .launchGracePeriod: return "Launch grace period"
        case .consecutiveLimit: return "Consecutive ad limit"
        case .ineligiblePlayback: return "Playback mode not eligible"
        case .providerUnavailable: return "Provider unavailable"
        case .loadFailed: return "Load failed"
        case .ineligible: return "Not eligible"
        }
    }
}
