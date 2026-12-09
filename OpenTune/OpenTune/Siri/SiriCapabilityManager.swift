import AppIntents
import Foundation
import UIKit

/// What the app can truthfully say about Siri support on this device. Everything here comes from
/// public APIs and the app's own registry. The app cannot see whether Siri or Apple Intelligence is
/// switched on, so it never claims that they are.
@MainActor
enum SiriCapabilityManager {
    struct Overview: Sendable {
        var totalActions: Int
        var availableActions: Int
        var categories: Int
        var appShortcuts: Int
        var backgroundActions: Int
        var foregroundActions: Int
        var siriTools: Int
        var appleSchemas: Int
        var confirmationActions: Int
        var systemVersion: String
        var deviceModel: String
        var supportsModernIntents: Bool
    }

    /// The Apple audio schemas this app adopts are available in iOS 27.0. The Xcode 27.0 SDK has no separate ToolIntent API.
    static var supportsModernIntents: Bool {
        if #available(iOS 27.0, *) { return true }
        return false
    }

    static var isIntegrationEnabled: Bool { FeatureFlags.isEnabled(FeatureFlags.appIntents) }

    static func missingFeatures(for action: SiriActionDescriptor) -> [SiriFeatureRequirement] {
        action.features.filter { !FeatureFlags.isEnabled($0.flag) }
    }

    /// An action is available when the integration is on, the OS supports it and its features are enabled.
    static func isAvailable(_ action: SiriActionDescriptor) -> Bool {
        isIntegrationEnabled && action.isAvailableOnThisOS && missingFeatures(for: action).isEmpty
    }

    static func overview() -> Overview {
        let all = SiriActionRegistry.all
        return Overview(
            totalActions: all.count,
            availableActions: all.count(where: isAvailable),
            categories: SiriActionRegistry.categories.count,
            appShortcuts: ListenifyAppShortcuts.intentIdentifiers.count,
            backgroundActions: all.count { $0.execution == .background },
            foregroundActions: all.count { $0.execution == .foreground },
            siriTools: all.count { $0.isTool },
            appleSchemas: all.count { $0.schema != nil },
            confirmationActions: all.count { $0.requiresConfirmation },
            systemVersion: UIDevice.current.systemVersion,
            deviceModel: UIDevice.current.localizedModel,
            supportsModernIntents: supportsModernIntents
        )
    }
}
