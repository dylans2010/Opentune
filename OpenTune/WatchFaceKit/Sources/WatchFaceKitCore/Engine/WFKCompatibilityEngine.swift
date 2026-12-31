import Foundation

public struct WFKCompatibilityIssue: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, Hashable, Sendable {
        case watchOSVersion
        case watchModel
        case deviceUnknown
        case pairedDeviceUnavailable
        case templateUnavailable
        case nativeTemplateMissing
        case distribution
    }

    public var id: String
    public var kind: Kind
    public var message: String
    public var recovery: String?

    public init(kind: Kind, message: String, recovery: String? = nil) {
        self.id = "\(kind.rawValue):\(message)"
        self.kind = kind
        self.message = message
        self.recovery = recovery
    }

    public var isBlocking: Bool {
        switch kind {
        case .watchOSVersion, .watchModel, .pairedDeviceUnavailable, .templateUnavailable, .nativeTemplateMissing:
            return true
        case .deviceUnknown, .distribution:
            return true
        }
    }
}

/// Result of checking one template (or native installation) against a device.
public struct WFKCompatibilityResult: Codable, Hashable, Sendable {
    public var isCompatible: Bool
    public var issues: [WFKCompatibilityIssue]
    public var nativeInstallationSupported: Bool
    public var summary: String

    public init(
        isCompatible: Bool,
        issues: [WFKCompatibilityIssue] = [],
        nativeInstallationSupported: Bool = false,
        summary: String
    ) {
        self.isCompatible = isCompatible
        self.issues = issues
        self.nativeInstallationSupported = nativeInstallationSupported
        self.summary = summary
    }
}

/// Decides which templates work on a given Apple Watch and whether a native
/// installation can be offered at all. A missing watch never blocks design:
/// it only removes device-specific checks and native installation.
public enum WFKCompatibilityEngine {
    public static func evaluate(template: WFKFaceTemplate, device: WFKDeviceProfile?) -> WFKCompatibilityResult {
        var issues: [WFKCompatibilityIssue] = []
        guard let device, device.isPaired else {
            return WFKCompatibilityResult(
                isCompatible: true,
                issues: [],
                nativeInstallationSupported: false,
                summary: "No Apple Watch connected. You can still create, preview and save this design."
            )
        }
        let requiredVersion = template.minimumWatchOS
        let current = device.watchOSVersionComponents
        if current.major > 0, current < requiredVersion {
            issues.append(WFKCompatibilityIssue(
                kind: .watchOSVersion,
                message: "Needs watchOS \(requiredVersion) or later. This Apple Watch has watchOS \(device.watchOSVersion).",
                recovery: "Update watchOS or choose another template."
            ))
        }
        if !template.supports(model: device.model), device.model != .unknown {
            issues.append(WFKCompatibilityIssue(
                kind: .watchModel,
                message: "\(template.displayName) does not support \(device.model.displayName).",
                recovery: "Choose a template that supports this Apple Watch."
            ))
        }
        let compatible = !issues.contains { $0.kind == .watchOSVersion || $0.kind == .watchModel }
        let native = compatible && device.supportsNativeFaceInstallation && template.nativeCapability.isValidated
        let summary: String
        if !compatible {
            summary = issues.first?.message ?? "Not compatible with this Apple Watch."
        } else if device.model == .unknown {
            summary = "Compatible with watchOS \(device.watchOSVersion). The model could not be identified, so model-specific features are not assumed."
        } else if native {
            summary = "Compatible with \(device.displayName). A validated native watch face template is available."
        } else {
            summary = "Compatible with \(device.displayName) as a Listenify in-app design."
        }
        return WFKCompatibilityResult(
            isCompatible: compatible,
            issues: issues,
            nativeInstallationSupported: native,
            summary: summary
        )
    }

    /// Templates compatible with the device. Without a device every template
    /// stays available so faces can be designed offline and without a watch.
    public static func availableTemplates(_ templates: [WFKFaceTemplate], for device: WFKDeviceProfile?) -> [WFKFaceTemplate] {
        guard let device, device.isPaired else { return templates }
        return templates.filter { evaluate(template: $0, device: device).isCompatible }
    }

    /// Customization controls allowed for the template on this device. Options
    /// the template does not use are hidden. When no validated native template
    /// exists, visual options apply to Listenify's in-app design only.
    public static func availableCustomizationOptions(template: WFKFaceTemplate, device: WFKDeviceProfile?) -> [WFKCustomizationOption] {
        guard evaluate(template: template, device: device).isCompatible else { return [] }
        return WFKCustomizationOption.allCases.filter { option in
            guard template.supports(option: option) else { return false }
            switch option {
            case .artworkSelection, .artworkCropping, .artworkPosition, .imageBrightness, .imageContrast, .blurIntensity:
                return template.artworkCapabilities.supportsArtwork
            case .dynamicArtwork:
                return template.artworkCapabilities.supportsDynamicArtwork
            default:
                return true
            }
        }
    }

    /// Native installation checks. This is deliberately stricter than template
    /// compatibility: it needs a paired watch, watchOS 9+, and a validated
    /// `.watchface` package registered for the template.
    public static func evaluateNativeInstallation(template: WFKFaceTemplate, device: WFKDeviceProfile?) -> WFKCompatibilityResult {
        var issues: [WFKCompatibilityIssue] = []
        guard let device, device.isPaired else {
            return WFKCompatibilityResult(
                isCompatible: false,
                issues: [WFKCompatibilityIssue(
                    kind: .pairedDeviceUnavailable,
                    message: "No Apple Watch is connected.",
                    recovery: "Open Listenify Connect and set up your Apple Watch."
                )],
                nativeInstallationSupported: false,
                summary: "Connect an Apple Watch to add a native watch face."
            )
        }
        if !device.hasKnownIdentity {
            issues.append(WFKCompatibilityIssue(
                kind: .deviceUnknown,
                message: "Listenify cannot confirm this Apple Watch model and watchOS version yet.",
                recovery: "Keep the Apple Watch near this iPhone and open Listenify on it once."
            ))
        }
        if !device.supportsNativeFaceInstallation {
            issues.append(WFKCompatibilityIssue(
                kind: .watchOSVersion,
                message: "Adding a watch face needs watchOS 9 or later.",
                recovery: "Update your Apple Watch, or use the design in Watch Face Mode."
            ))
        }
        if !template.nativeCapability.isValidated {
            issues.append(WFKCompatibilityIssue(
                kind: .nativeTemplateMissing,
                message: template.nativeCapability.unavailableReason ?? "No validated native template is available for this preset.",
                recovery: "Use this design in Listenify's in-app Watch Face Mode, or import a .watchface file exported from Apple's Watch app."
            ))
        }
        let compatible = issues.isEmpty
        return WFKCompatibilityResult(
            isCompatible: compatible,
            issues: issues,
            nativeInstallationSupported: compatible,
            summary: compatible
                ? "Ready to send to \(device.displayName). Apple Watch asks you to confirm the face."
                : "This face can be saved as a Listenify design, but cannot be added to Apple Watch."
        )
    }

    public static func compatibilityMetadata(template: WFKFaceTemplate, device: WFKDeviceProfile?, now: Date = Date()) -> WFKCompatibilityMetadata {
        let result = evaluateNativeInstallation(template: template, device: device)
        let identifier = result.nativeInstallationSupported ? template.nativeCapability.identifier : nil
        return WFKCompatibilityMetadata(
            minimumWatchOSVersion: template.minimumWatchOSVersion,
            renderingMode: identifier == nil ? .inAppSimulated : .nativeSystemFace,
            validatedModelIdentifiers: device?.modelIdentifier.map { [$0] } ?? [],
            nativeTemplateIdentifier: identifier,
            lastValidatedAt: identifier == nil ? nil : now
        )
    }
}
