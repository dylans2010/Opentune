import Foundation

/// A browsable collection in the gallery. Collections are views over the
/// template catalogue, not separate face types.
public struct WFKFaceCollection: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var subtitle: String
    public var symbol: String
    public var templateIDs: [String]

    public init(id: String, title: String, subtitle: String, symbol: String, templateIDs: [String]) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.templateIDs = templateIDs
    }
}

/// The template catalogue plus native template promotion. A preset becomes
/// natively installable only when a validated `WFKNativeTemplateDescriptor`
/// matches its preset id and carries a safe `.watchface` file name.
public struct WFKTemplateEngine: Sendable {
    public let templates: [WFKFaceTemplate]
    public let nativeTemplates: [WFKNativeTemplateDescriptor]

    public init(
        nativeTemplates: [WFKNativeTemplateDescriptor] = [],
        presets: [WFKFaceTemplate] = WFKPresetCatalog.all
    ) {
        var validatedByPreset: [String: String] = [:]
        let usable = nativeTemplates.filter {
            WFKPackageValidator.isSafeFileName($0.fileName)
                && $0.fileName.lowercased().hasSuffix(".\(WFKConstants.nativeFaceExtension)")
                && !$0.id.isEmpty
                && $0.fileSizeBytes > 0
        }
        for descriptor in usable {
            // A template can serve several presets (presetIDs). Every preset it
            // serves is promoted; the resolver still picks among variants.
            let presetIDs = descriptor.allPresetIDs.isEmpty ? [descriptor.presetID] : descriptor.allPresetIDs
            for presetID in presetIDs where validatedByPreset[presetID] == nil {
                validatedByPreset[presetID] = descriptor.id
            }
        }
        self.nativeTemplates = usable
        self.templates = presets.map { preset in
            preset.validated(with: validatedByPreset[preset.id])
        }
    }

    public func template(id: String) -> WFKFaceTemplate? {
        templates.first { $0.id == id }
    }

    public func templates(in category: WFKFaceCategory) -> [WFKFaceTemplate] {
        templates.filter { $0.category == category }
    }

    public var categories: [WFKFaceCategory] {
        WFKFaceCategory.allCases.filter { category in templates.contains { $0.category == category } }
    }

    /// Featured selection shown on the Create Watch Face main screen.
    public var featured: [WFKFaceTemplate] {
        let order = [
            "com.listenify.face.artwork",
            "com.listenify.face.modular",
            "com.listenify.face.rewind",
            "com.listenify.face.vinyl",
            "com.listenify.face.analog",
            "com.listenify.face.signature",
        ]
        return order.compactMap { template(id: $0) }
    }

    public func templates(ids: [String]) -> [WFKFaceTemplate] {
        ids.compactMap { template(id: $0) }
    }

    public func nativeDescriptor(for template: WFKFaceTemplate) -> WFKNativeTemplateDescriptor? {
        guard let identifier = template.nativeCapability.identifier else { return nil }
        return nativeTemplates.first { $0.id == identifier }
    }

    public func nativeTemplate(for template: WFKFaceTemplate) -> WFKNativeTemplateDescriptor? {
        nativeDescriptor(for: template)
    }

    /// Text search over name, summary, keywords and category.
    public func search(_ query: String) -> [WFKFaceTemplate] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return templates }
        return templates.filter { template in
            template.displayName.lowercased().contains(needle)
                || template.summary.lowercased().contains(needle)
                || template.category.title.lowercased().contains(needle)
                || template.keywords.contains { $0.lowercased().contains(needle) }
        }
    }

    public func filtered(for device: WFKDeviceProfile?, category: WFKFaceCategory? = nil, query: String = "") -> [WFKFaceTemplate] {
        var result = WFKCompatibilityEngine.availableTemplates(templates, for: device)
        if let category {
            result = result.filter { $0.category == category }
        }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !needle.isEmpty {
            let ids = Set(search(needle).map(\.id))
            result = result.filter { ids.contains($0.id) }
        }
        return result
    }

    /// Browse Collections: six category collections, an in-app collection and,
    /// when present, a native-ready collection containing only validated faces.
    public var collections: [WFKFaceCollection] {
        var result: [WFKFaceCollection] = WFKFaceCategory.allCases.compactMap { category in
            let ids = templates(in: category).map(\.id)
            guard !ids.isEmpty else { return nil }
            return WFKFaceCollection(
                id: "collection.\(category.rawValue)",
                title: category.title,
                subtitle: category.subtitle,
                symbol: category.symbol,
                templateIDs: ids
            )
        }
        let nativeIDs = templates.filter { $0.nativeCapability.isValidated }.map(\.id)
        if !nativeIDs.isEmpty {
            result.append(WFKFaceCollection(
                id: "collection.native",
                title: "Native Watch Faces",
                subtitle: "Validated Apple Watch face templates ready to add",
                symbol: "applewatch",
                templateIDs: nativeIDs
            ))
        }
        result.append(WFKFaceCollection(
            id: "collection.all",
            title: "All Designs",
            subtitle: "Every Listenify design preset",
            symbol: "square.grid.2x2.fill",
            templateIDs: templates.map(\.id)
        ))
        return result
    }

    /// Categories that contain at least one native-ready template.
    public var nativeReadyTemplates: [WFKFaceTemplate] {
        templates.filter { $0.nativeCapability.isValidated }
    }
}
