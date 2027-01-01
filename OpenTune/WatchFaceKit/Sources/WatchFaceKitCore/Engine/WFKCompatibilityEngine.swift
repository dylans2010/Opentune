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

    /// Blocking issues prevent installation. Unknown optional device details
    /// and distribution reminders are informational only: Apple Watch makes
    /// the final check when the face is added.
    public var isBlocking: Bool {
        switch kind {
        case .watchOSVersion, .watchModel, .pairedDeviceUnavailable, .templateUnavailable, .nativeTemplateMissing:
            return true
        case .deviceUnknown, .distribution:
            return false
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

    public var blockingIssues: [WFKCompatibilityIssue] {
        issues.filter(\.isBlocking)
    }
}

/// Decides which templates work on a given Apple Watch and whether a native
/// installation can be offered at all. A missing watch never blocks design:
/// it only removes device-specific checks and native installation.
///
/// Listenify keeps watchOS 9 as the minimum. Unknown model or watchOS details
/// never block installation by themselves; they produce a non-blocking note
/// and the documented ClockKit result decides availability.
public enum WFKCompatibilityEngine {
    public static let minimumNativeWatchOS = WFKVersionComponents(major: 9, minor: 0)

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
        if device.hasKnownWatchOSVersion {
            let current = device.watchOSVersionComponents
            if current < requiredVersion {
                issues.append(WFKCompatibilityIssue(
                    kind: .watchOSVersion,
                    message: "Needs watchOS \(template.minimumWatchOSVersion) or later. This Apple Watch has watchOS \(device.watchOSVersion).",
                    recovery: "Update watchOS or choose another template."
                ))
            }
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

    /// Compatibility of a native template registry entry with a device.
    ///
    /// - A paired watch is required (Apple's documented `WCSession.isPaired`
    ///   prerequisite before offering a face).
    /// - watchOS 9+ is always required.
    /// - A known watchOS version below the template minimum blocks.
    /// - A known watch model outside the template's list blocks.
    /// - Unknown model or watchOS details are non-blocking notes.
    public static func evaluateNativeTemplate(
        _ descriptor: WFKNativeTemplateDescriptor,
        device: WFKDeviceProfile?
    ) -> WFKCompatibilityResult {
        guard let device, device.isPaired else {
            return WFKCompatibilityResult(
                isCompatible: false,
                issues: [
                    WFKCompatibilityIssue(
                        kind: .pairedDeviceUnavailable,
                        message: "No Apple Watch is connected.",
                        recovery: "Open Listenify Connect and set up your Apple Watch."
                    ),
                ],
                nativeInstallationSupported: false,
                summary: "Connect an Apple Watch to add a native watch face."
            )
        }

        let templateMinimum = descriptor.minimumWatchOS
        let required = templateMinimum > minimumNativeWatchOS ? templateMinimum : minimumNativeWatchOS
        var issues = deviceCompatibilityIssues(
            displayName: descriptor.displayName,
            requiredWatchOS: required,
            requiredWatchOSString: required.string,
            supportsModel: { descriptor.supports(model: $0) },
            device: device
        )

        if descriptor.restrictions.requiresAppStoreDistribution {
            issues.append(WFKCompatibilityIssue(
                kind: .distribution,
                message: "This face includes Listenify complications. Apple accepts them only from an App Store or TestFlight build of Listenify.",
                recovery: "Use a TestFlight or App Store build, or choose a template that contains only Apple's complications."
            ))
        }

        let blocking = issues.filter(\.isBlocking)
        let compatible = blocking.isEmpty
        let summary: String
        if !compatible {
            summary = blocking.first?.message ?? "Not compatible with this Apple Watch."
        } else if !device.hasKnownIdentity {
            summary = "Watch details could not be fully read. Apple Watch makes the final compatibility check when you add the face."
        } else {
            summary = "Compatible with \(device.displayName)."
        }
        return WFKCompatibilityResult(
            isCompatible: compatible,
            issues: issues,
            nativeInstallationSupported: compatible,
            summary: summary
        )
    }

    /// Native installation checks for a preset. Deliberately stricter than
    /// template compatibility: it needs a paired watch, watchOS 9+, and a
    /// validated `.watchface` template registered for the preset. Missing
    /// device details never block the offer; they show as a note.
    public static func evaluateNativeInstallation(template: WFKFaceTemplate, device: WFKDeviceProfile?) -> WFKCompatibilityResult {
        guard let device, device.isPaired else {
            return WFKCompatibilityResult(
                isCompatible: false,
                issues: [
                    WFKCompatibilityIssue(
                        kind: .pairedDeviceUnavailable,
                        message: "No Apple Watch is connected.",
                        recovery: "Open Listenify Connect and set up your Apple Watch."
                    ),
                ],
                nativeInstallationSupported: false,
                summary: "Connect an Apple Watch to add a native watch face."
            )
        }

        let templateMinimum = template.minimumWatchOS
        let required = templateMinimum > minimumNativeWatchOS ? templateMinimum : minimumNativeWatchOS
        var issues = deviceCompatibilityIssues(
            displayName: template.displayName,
            requiredWatchOS: required,
            requiredWatchOSString: required.string,
            supportsModel: { template.supports(model: $0) },
            device: device
        )
        if !template.nativeCapability.isValidated {
            issues.append(WFKCompatibilityIssue(
                kind: .nativeTemplateMissing,
                message: template.nativeCapability.unavailableReason ?? "No validated native template is available for this preset.",
                recovery: "Use this design in Listenify's in-app Watch Face Mode, or import a .watchface file exported from Apple's Watch app."
            ))
        }
        let blocking = issues.filter(\.isBlocking)
        let compatible = blocking.isEmpty
        let native = compatible && template.nativeCapability.isValidated
        let summary: String
        if !compatible {
            summary = blocking.first?.message ?? "This face can be saved as a Listenify design, but cannot be added to Apple Watch."
        } else if native {
            summary = "Ready to send to \(device.displayName). Apple Watch asks you to confirm the face."
        } else {
            summary = "This face can be saved as a Listenify design, but cannot be added to Apple Watch."
        }
        return WFKCompatibilityResult(
            isCompatible: compatible,
            issues: issues,
            nativeInstallationSupported: native,
            summary: summary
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

    // MARK: Private

    private static func deviceCompatibilityIssues(
        displayName: String,
        requiredWatchOS: WFKVersionComponents,
        requiredWatchOSString: String,
        supportsModel: (WFKWatchModel) -> Bool,
        device: WFKDeviceProfile
    ) -> [WFKCompatibilityIssue] {
        var issues: [WFKCompatibilityIssue] = []
        if device.hasKnownWatchOSVersion {
            let current = device.watchOSVersionComponents
            if current < requiredWatchOS {
                issues.append(WFKCompatibilityIssue(
                    kind: .watchOSVersion,
                    message: "\(displayName) needs watchOS \(requiredWatchOSString) or later. This Apple Watch has watchOS \(device.watchOSVersion).",
                    recovery: "Update watchOS or use Listenify Watch Face Mode instead."
                ))
            }
        } else {
            issues.append(WFKCompatibilityIssue(
                kind: .deviceUnknown,
                message: "Listenify cannot read this Apple Watch's watchOS version yet. Apple Watch checks the template when you add it.",
                recovery: "Keep the watch nearby and open Listenify on it once if installation does not proceed."
            ))
        }
        if device.hasKnownModel {
            let model = device.model
            if !supportsModel(model) {
                issues.append(WFKCompatibilityIssue(
                    kind: .watchModel,
                    message: "\(displayName) is not listed for \(model.displayName).",
                    recovery: "Choose a template that supports this Apple Watch, or use Watch Face Mode."
                ))
            }
        } else {
            issues.append(WFKCompatibilityIssue(
                kind: .deviceUnknown,
                message: "Listenify cannot identify this Apple Watch model yet. Apple Watch checks face availability when you add it.",
                recovery: nil
            ))
        }
        return issues
    }
}
