import Foundation

/// A provider that can refresh advertising consent status (for example
/// Google's User Messaging Platform adapter).
public protocol AKAdConsentHandling: AnyObject, Sendable {
    func refreshConsentStatus() async -> AKAdConsentStatus
}

/// Tracks consent state. Unknown consent stays fail-closed for any provider
/// that requires consent.
public actor AKAdConsentManager {
    private var status: AKAdConsentStatus = .unknown

    public init(initialStatus: AKAdConsentStatus = .unknown) {
        self.status = initialStatus
    }

    public func currentStatus() -> AKAdConsentStatus {
        status
    }

    public func updateStatus(_ newStatus: AKAdConsentStatus) {
        status = newStatus
    }

    /// Asks the active provider for its current consent state. Providers that
    /// require no consent resolve to `.notRequired`; everything else stays
    /// fail-closed until a real answer arrives.
    @discardableResult
    public func refresh(using provider: (any AKAdProvider)?) async -> AKAdConsentStatus {
        guard let provider else { return status }
        if let handling = provider as? AKAdConsentHandling {
            let refreshed = await handling.refreshConsentStatus()
            status = refreshed
            return refreshed
        }
        if !provider.capabilities.requiresConsent {
            if status != .requiredNotGranted {
                status = .notRequired
            }
            return status
        }
        return status
    }

    public func reset() {
        status = .unknown
    }
}
