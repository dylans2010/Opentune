import Foundation

/// Server-controlled availability for Create Watch Face.
///
/// The iOS app injects the existing `FeatureFlags` lookup:
/// `WFKFeatureAvailability(provider: { FeatureFlags.isEnabled(FeatureFlags.createWatchFace) })`.
/// The watch app and widget extension read the value that the iPhone syncs
/// through the existing WatchConnectivity session, so a disabled feature also
/// disappears on the watch without giving the watch its own flag service.
public struct WFKFeatureAvailability: Sendable {
    /// Must stay identical to the bundled plist key in
    /// `CloudShared/FeatureFlagsList.plist`.
    public static let flagIdentifier = "com.Listenify.CreateWatchFace.isEnabled"

    private let provider: @Sendable () -> Bool

    public init(provider: @escaping @Sendable () -> Bool) {
        self.provider = provider
    }

    public static let disabled = WFKFeatureAvailability(provider: { false })
    public static let enabled = WFKFeatureAvailability(provider: { true })

    public var isEnabled: Bool {
        provider()
    }

    /// Deep-link paths that must be blocked when the feature is off.
    public static let deepLinkHosts: Set<String> = [
        "watch-face", "watchface", "watch-faces", "watchfaces", "create-watch-face",
    ]

    /// True when a URL targets Create Watch Face. Used to block deep links
    /// when the feature flag is off while still allowing other Listenify links.
    public static func isWatchFaceDeepLink(_ url: URL) -> Bool {
        if let host = url.host?.lowercased(), deepLinkHosts.contains(host) {
            return true
        }
        let first = url.pathComponents.dropFirst().first?.lowercased() ?? ""
        return deepLinkHosts.contains(first)
    }
}

/// The ways a Listenify face can be shown. A preset is `.simulated` until a
/// validated native `.watchface` package exists for it.
public enum WFKRenderingMode: String, Codable, Hashable, Sendable, CaseIterable {
    /// Drawn by Listenify: the editor preview, widgets, and Watch Face Mode.
    case inAppSimulated
    /// A validated native Apple Watch face package that can be sent to the
    /// system watch face library through ClockKit.
    case nativeSystemFace

    public var title: String {
        switch self {
        case .inAppSimulated: return "Listenify In-App Design"
        case .nativeSystemFace: return "Native Apple Watch Face"
        }
    }
}
