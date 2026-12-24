import Foundation
#if canImport(AppTrackingTransparency) && (os(iOS) || os(macOS) || os(tvOS))
import AppTrackingTransparency
#endif

/// App Tracking Transparency bridge. AdKit never prompts automatically; a
/// prompt is only requested when the chosen provider requires it and the
/// configuration explicitly allows automatic prompting.
public actor AKAdTrackingManager {
    public init() {}

    public func refreshStatus() -> AKAdTrackingStatus {
        #if canImport(AppTrackingTransparency) && (os(iOS) || os(macOS) || os(tvOS))
        return Self.map(ATTrackingManager.trackingAuthorizationStatus)
        #else
        return .unavailable
        #endif
    }

    /// Requests ATT permission only if the system still has not determined a
    /// status, advertising is enabled and automatic prompting is allowed.
    public func requestAuthorizationIfAllowed(allowPrompt: Bool, advertisingEnabled: Bool) async -> AKAdTrackingStatus {
        #if canImport(AppTrackingTransparency) && (os(iOS) || os(macOS) || os(tvOS))
        let current = ATTrackingManager.trackingAuthorizationStatus
        guard current == .notDetermined, allowPrompt, advertisingEnabled else {
            return Self.map(current)
        }
        let status = await withCheckedContinuation { continuation in
            ATTrackingManager.requestTrackingAuthorization { newStatus in
                continuation.resume(returning: newStatus)
            }
        }
        return Self.map(status)
        #else
        return .unavailable
        #endif
    }

    #if canImport(AppTrackingTransparency) && (os(iOS) || os(macOS) || os(tvOS))
    private static func map(_ status: ATTrackingManager.AuthorizationStatus) -> AKAdTrackingStatus {
        switch status {
        case .authorized: return .authorized
        case .denied: return .denied
        case .restricted: return .restricted
        case .notDetermined: return .notDetermined
        @unknown default: return .unavailable
        }
    }
    #endif
}
