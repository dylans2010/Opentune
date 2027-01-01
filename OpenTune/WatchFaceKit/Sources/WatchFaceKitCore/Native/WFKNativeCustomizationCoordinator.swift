import Foundation

/// How one Listenify editor option relates to an installed native Apple Watch
/// face. Apple's documented APIs do not let an app rewrite `.watchface`
/// contents, so Listenify must say exactly what the native face will contain.
public enum WFKNativeCustomizationSupport: String, Codable, CaseIterable, Hashable, Sendable {
    /// The exported template already contains this configuration.
    case nativeConfiguration
    /// Another preconfigured native template variant provides this choice.
    case templateVariant
    /// The user can change this in Apple's Watch app after adding the face.
    case manualWatchApp
    /// Supported only by the editable Listenify design and Watch Face Mode.
    case listenifyOnly
    /// Not available for this face at all.
    case unsupported

    public var title: String {
        switch self {
        case .nativeConfiguration: return "In This Watch Face"
        case .templateVariant: return "Other Template Variant"
        case .manualWatchApp: return "Set in Watch App"
        case .listenifyOnly: return "Listenify Design Only"
        case .unsupported: return "Not Available"
        }
    }

    public var summary: String {
        switch self {
        case .nativeConfiguration: return "The installed face already uses this setting."
        case .templateVariant: return "Choose a different Listenify native template variant to get this setting."
        case .manualWatchApp: return "You can adjust this in Apple's Watch app after adding the face."
        case .listenifyOnly: return "This stays in your Listenify design and Watch Face Mode; the installed face does not include it."
        case .unsupported: return "Neither the installed face nor Listenify can apply this here."
        }
    }

    public var systemImage: String {
        switch self {
        case .nativeConfiguration: return "checkmark.seal.fill"
        case .templateVariant: return "square.stack.3d.up.fill"
        case .manualWatchApp: return "applewatch"
        case .listenifyOnly: return "iphone"
        case .unsupported: return "nosign"
        }
    }
}

/// One option a specific native template declares or overrides.
public struct WFKNativeCustomizationCapability: Codable, Hashable, Sendable {
    public var option: WFKCustomizationOption
    public var support: WFKNativeCustomizationSupport
    public var detail: String?

    public init(
        option: WFKCustomizationOption,
        support: WFKNativeCustomizationSupport,
        detail: String? = nil
    ) {
        self.option = option
        self.support = support
        self.detail = detail
    }

    private enum CodingKeys: String, CodingKey {
        case option, support, detail
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        option = try c.decode(WFKCustomizationOption.self, forKey: .option)
        support = try c.decode(WFKNativeCustomizationSupport.self, forKey: .support)
        detail = try c.decodeIfPresent(String.self, forKey: .detail)
    }
}

/// Classification of one editor option for a template.
public struct WFKNativeCustomizationClassification: Codable, Hashable, Sendable, Identifiable {
    public var option: WFKCustomizationOption
    public var support: WFKNativeCustomizationSupport
    public var explanation: String

    public init(option: WFKCustomizationOption, support: WFKNativeCustomizationSupport, explanation: String) {
        self.option = option
        self.support = support
        self.explanation = explanation
    }

    public var id: String { option.rawValue }
    public var title: String { option.title }
}

/// Maps every Listenify customization option to what the native template can
/// actually carry. The exported `.watchface` file is never modified: options
/// that cannot be represented are reported as design-only or Watch app steps,
/// and are never silently dropped from the saved Listenify design.
public enum WFKNativeCustomizationCoordinator {
    public static func classification(
        for option: WFKCustomizationOption,
        descriptor: WFKNativeTemplateDescriptor
    ) -> WFKNativeCustomizationClassification {
        if let declared = descriptor.customizationCapabilities.first(where: { $0.option == option }) {
            let explanation = declared.detail?.trimmingCharacters(in: .whitespacesAndNewlines)
            return WFKNativeCustomizationClassification(
                option: option,
                support: declared.support,
                explanation: (explanation?.isEmpty == false ? explanation! : declared.support.summary)
            )
        }
        return (defaultClassification(for: option, family: descriptor.faceFamily))
    }

    /// Classification for every option the template's editor exposes. When
    /// `template` is nil, every known option is classified.
    public static func classifications(
        for descriptor: WFKNativeTemplateDescriptor,
        template: WFKFaceTemplate? = nil
    ) -> [WFKNativeCustomizationClassification] {
        let options = template?.customizationOptions ?? WFKCustomizationOption.allCases
        return WFKCustomizationOption.allCases
            .filter { options.contains($0) }
            .map { classification(for: $0, descriptor: descriptor) }
    }

    /// Options that the user can set in the Listenify editor but that the
    /// installed native template will not carry. Shown before installation so
    /// nothing is silently discarded.
    public static func designOnlyOptions(
        for descriptor: WFKNativeTemplateDescriptor,
        template: WFKFaceTemplate? = nil
    ) -> [WFKNativeCustomizationClassification] {
        classifications(for: descriptor, template: template).filter { $0.support == .listenifyOnly }
    }

    public static func manualWatchAppOptions(
        for descriptor: WFKNativeTemplateDescriptor,
        template: WFKFaceTemplate? = nil
    ) -> [WFKNativeCustomizationClassification] {
        classifications(for: descriptor, template: template).filter { $0.support == .manualWatchApp }
    }

    /// Short factual summary of what the installed native template contains.
    public static func nativeSummaryLines(for descriptor: WFKNativeTemplateDescriptor) -> [String] {
        var lines: [String] = []
        lines.append("Template: \(descriptor.displayName) (version \(descriptor.resourceVersion))")
        lines.append("Face family: \(descriptor.faceFamily.title)")
        lines.append("Requires watchOS \(descriptor.minimumWatchOSVersion) or later")
        if descriptor.supportedComplicationFamilies.isEmpty {
            lines.append("Complications: Apple's own complications only")
        } else {
            let families = descriptor.supportedComplicationFamilies.map(\.title).joined(separator: ", ")
            lines.append("Complications: \(families)")
        }
        if descriptor.restrictions.requiresAppStoreDistribution {
            lines.append("Complication rule: Apple accepts Listenify complications only from an App Store or TestFlight build of Listenify.")
        }
        lines.append(contentsOf: descriptor.restrictions.notes)
        return lines
    }

    /// One-line warning for the editor when a native template is available.
    public static func designOnlyNotice(
        for descriptor: WFKNativeTemplateDescriptor,
        template: WFKFaceTemplate? = nil
    ) -> String? {
        let designOnly = designOnlyOptions(for: descriptor, template: template)
        guard !designOnly.isEmpty else { return nil }
        let names = designOnly.map(\.option.title).joined(separator: ", ")
        return "The installed native face “\(descriptor.displayName)” does not include: \(names). These settings stay in your Listenify design and Watch Face Mode."
    }

    private static func defaultClassification(
        for option: WFKCustomizationOption,
        family: WFKNativeFaceFamily
    ) -> WFKNativeCustomizationClassification {
        switch option {
        case .primaryColor, .secondaryColor, .accentColor, .backgroundColor:
            if family == .photos {
                return WFKNativeCustomizationClassification(
                    option: option,
                    support: .listenifyOnly,
                    explanation: "The Photos face has no color option in the Watch app. Your colors stay in the Listenify design and Watch Face Mode."
                )
            }
            return WFKNativeCustomizationClassification(
                option: option,
                support: .manualWatchApp,
                explanation: "The installed template has fixed colors. You can change the face color in Apple's Watch app after adding it. Your Listenify colors stay in this design."
            )
        case .artworkSelection, .artworkCropping, .artworkPosition, .imageBrightness, .imageContrast, .blurIntensity, .gradientAppearance, .backgroundOverlays:
            if family == .photos {
                return WFKNativeCustomizationClassification(
                    option: option,
                    support: .manualWatchApp,
                    explanation: "Export this artwork with Listenify's Photos Face preparation, then choose it for the Photos face in Apple's Watch app. The installed template keeps its own photo until you do."
                )
            }
            return WFKNativeCustomizationClassification(
                option: option,
                support: .listenifyOnly,
                explanation: "This artwork treatment is drawn by Listenify. The installed native template keeps its own background. It stays in your Listenify design and Watch Face Mode."
            )
        case .dynamicArtwork:
            return WFKNativeCustomizationClassification(
                option: option,
                support: .listenifyOnly,
                explanation: "Native watch faces do not follow playback automatically. Music-reactive artwork runs only in Listenify Watch Face Mode."
            )
        case .complicationVisibility, .complicationPlacement:
            return WFKNativeCustomizationClassification(
                option: option,
                support: .manualWatchApp,
                explanation: "The installed template has a fixed set of complications. Choose which Listenify complication appears in each position in Apple's Watch app after adding the face."
            )
        case .typographyPresets:
            return WFKNativeCustomizationClassification(
                option: option,
                support: .listenifyOnly,
                explanation: "The installed template uses the system font of its watch face family. Typography stays in your Listenify design and Watch Face Mode."
            )
        case .clockStyles, .clockPositioning:
            if family == .photos || family == .digital || family == .modular {
                return WFKNativeCustomizationClassification(
                    option: option,
                    support: .manualWatchApp,
                    explanation: "Apple's Watch app can adjust the clock style or position for some face families. Your exact Listenify clock layout stays in the Listenify design."
                )
            }
            return WFKNativeCustomizationClassification(
                option: option,
                support: .listenifyOnly,
                explanation: "The installed template keeps its exported clock layout. This clock layout stays in your Listenify design and Watch Face Mode."
            )
        }
    }
}
