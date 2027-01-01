import Foundation

/// Locates local files for a template descriptor.
public protocol WFKNativeTemplateResourceLocating: Sendable {
    func resourceURL(for descriptor: WFKNativeTemplateDescriptor) -> URL?
    func previewURL(for descriptor: WFKNativeTemplateDescriptor) -> URL?
}

/// Fixed map of file names to URLs. Used by tests, the cache and imported
/// template storage.
public struct WFKStaticTemplateResourceLocator: WFKNativeTemplateResourceLocating {
    public var resources: [String: URL]
    public var previews: [String: URL]

    public init(resources: [String: URL] = [:], previews: [String: URL] = [:]) {
        self.resources = resources
        self.previews = previews
    }

    public func resourceURL(for descriptor: WFKNativeTemplateDescriptor) -> URL? {
        resources[descriptor.fileName]
    }

    public func previewURL(for descriptor: WFKNativeTemplateDescriptor) -> URL? {
        if let name = descriptor.previewAssetName, let url = previews[name] {
            return url
        }
        return previews[(descriptor.fileName as NSString).deletingPathExtension + "-preview"]
    }
}

/// Looks up bundled `.watchface` files and preview images inside the app
/// bundle. All Apple targets flatten or preserve resource folders depending on
/// how the folder was added, so every documented location is checked.
public struct WFKBundleTemplateResourceLocator: WFKNativeTemplateResourceLocating {
    public let bundle: Bundle

    public init(bundle: Bundle = .main) {
        self.bundle = bundle
    }

    public func resourceURL(for descriptor: WFKNativeTemplateDescriptor) -> URL? {
        guard WFKPackageValidator.isSafeFileName(descriptor.fileName) else { return nil }
        let base = (descriptor.fileName as NSString).deletingPathExtension
        let ext = (descriptor.fileName as NSString).pathExtension
        let family = descriptor.faceFamily.storageDirectory
        let subdirectories: [String?] = [
            "\(WFKConstants.nativeTemplatesFolder)/\(family)",
            "Resources/\(WFKConstants.nativeTemplatesFolder)/\(family)",
            WFKConstants.nativeTemplatesFolder,
            "Resources/\(WFKConstants.nativeTemplatesFolder)",
            "WatchFaceKit/Resources/\(WFKConstants.nativeTemplatesFolder)/\(family)",
            nil,
        ]
        for subdirectory in subdirectories {
            if let url = bundle.url(forResource: base, withExtension: ext, subdirectory: subdirectory) {
                return url
            }
            if let candidate = WFKBundleTemplateResourceLocator.directURL(
                bundle: bundle,
                subdirectory: subdirectory,
                fileName: descriptor.fileName
            ) {
                return candidate
            }
        }
        return nil
    }

    public func previewURL(for descriptor: WFKNativeTemplateDescriptor) -> URL? {
        var names: [String] = []
        if let previewAssetName = descriptor.previewAssetName, WFKPackageValidator.isSafeFileName(previewAssetName) {
            names.append(previewAssetName)
        }
        let fallback = (descriptor.fileName as NSString).deletingPathExtension + "-preview"
        if WFKPackageValidator.isSafeFileName(fallback), !names.contains(fallback) {
            names.append(fallback)
        }
        let subdirectories: [String?] = [
            WFKConstants.templatePreviewsFolder,
            "Resources/\(WFKConstants.templatePreviewsFolder)",
            "WatchFaceKit/Resources/\(WFKConstants.templatePreviewsFolder)",
            nil,
        ]
        for name in names {
            let nsName = name as NSString
            let explicitExtension = nsName.pathExtension.isEmpty ? nil : nsName.pathExtension
            let base = explicitExtension == nil ? name : nsName.deletingPathExtension
            let extensions = explicitExtension.map { [$0] } ?? ["png", "jpg", "jpeg"]
            for ext in extensions {
                for subdirectory in subdirectories {
                    if let url = bundle.url(forResource: base, withExtension: ext, subdirectory: subdirectory) {
                        return url
                    }
                    if let candidate = WFKBundleTemplateResourceLocator.directURL(
                        bundle: bundle,
                        subdirectory: subdirectory,
                        fileName: "\(base).\(ext)"
                    ) {
                        return candidate
                    }
                }
            }
        }
        return nil
    }

    private static func directURL(bundle: Bundle, subdirectory: String?, fileName: String) -> URL? {
        guard WFKPackageValidator.isSafeFileName(fileName), let resourceURL = bundle.resourceURL else { return nil }
        var candidate = resourceURL
        if let subdirectory, !subdirectory.isEmpty {
            candidate.appendPathComponent(subdirectory, isDirectory: true)
        }
        candidate.appendPathComponent(fileName)
        return FileManager.default.fileExists(atPath: candidate.path) ? candidate : nil
    }
}

/// Tries several locators in order (for example bundled resources, then the
/// downloaded cache, then the imported template store).
public struct WFKCompositeTemplateResourceLocator: WFKNativeTemplateResourceLocating {
    public let locators: [any WFKNativeTemplateResourceLocating]

    public init(_ locators: [any WFKNativeTemplateResourceLocating]) {
        self.locators = locators
    }

    public func resourceURL(for descriptor: WFKNativeTemplateDescriptor) -> URL? {
        for locator in locators {
            if let url = locator.resourceURL(for: descriptor) {
                return url
            }
        }
        return nil
    }

    public func previewURL(for descriptor: WFKNativeTemplateDescriptor) -> URL? {
        for locator in locators {
            if let url = locator.previewURL(for: descriptor) {
                return url
            }
        }
        return nil
    }
}

/// Read-only access to the descriptors held by one source.
public protocol WFKNativeTemplateManifestProviding: Sendable {
    var source: WFKNativeTemplateSource { get }
    func descriptors() -> [WFKNativeTemplateDescriptor]
}

/// Fixed list provider for bundled, cached, remote or imported descriptors.
public struct WFKStaticTemplateManifestProvider: WFKNativeTemplateManifestProviding {
    public let source: WFKNativeTemplateSource
    public let items: [WFKNativeTemplateDescriptor]

    public init(source: WFKNativeTemplateSource, descriptors: [WFKNativeTemplateDescriptor]) {
        self.source = source
        self.items = descriptors
    }

    public func descriptors() -> [WFKNativeTemplateDescriptor] {
        items.map { descriptor in
            guard descriptor.distributionSource != source else { return descriptor }
            var copy = descriptor
            copy.distributionSource = source
            return copy
        }
    }
}

/// Bundles the registry descriptors with their resource locator so callers can
/// resolve candidates for one preset without touching the file system layout.
public struct WFKNativeTemplateProvider: Sendable {
    public var descriptors: [WFKNativeTemplateDescriptor]
    public var locator: any WFKNativeTemplateResourceLocating

    public init(
        descriptors: [WFKNativeTemplateDescriptor] = [],
        locator: any WFKNativeTemplateResourceLocating = WFKStaticTemplateResourceLocator()
    ) {
        self.descriptors = descriptors
        self.locator = locator
    }

    public func candidates(forPresetID presetID: String) -> [WFKNativeTemplateDescriptor] {
        descriptors.filter { $0.serves(presetID: presetID) && $0.releaseStatus != .draft }
    }

    public func localCandidates(forPresetID presetID: String) -> [WFKNativeTemplateDescriptor] {
        candidates(forPresetID: presetID).filter { $0.distributionSource.isLocalResource }
    }

    public func remoteCandidates(forPresetID presetID: String) -> [WFKNativeTemplateDescriptor] {
        candidates(forPresetID: presetID).filter { $0.distributionSource == .remote }
    }

    public func fileURL(for descriptor: WFKNativeTemplateDescriptor) -> URL? {
        guard descriptor.distributionSource.isLocalResource else { return nil }
        return locator.resourceURL(for: descriptor)
    }

    public func previewURL(for descriptor: WFKNativeTemplateDescriptor) -> URL? {
        locator.previewURL(for: descriptor)
    }
}

/// Loads the bundled manifests and the developer acquisition catalog from the
/// app bundle. Missing resources return empty values and never fabricate a
/// template entry.
public enum WFKNativeTemplateCatalog {
    public static func bundledManifest(bundle: Bundle = .main) -> WFKNativeTemplateManifest {
        guard let url = findResource(
            named: WFKConstants.bundledTemplateManifestResource,
            withExtension: "json",
            in: [WFKConstants.templateManifestsFolder, "Resources/\(WFKConstants.templateManifestsFolder)"],
            bundle: bundle
        ), let data = try? Data(contentsOf: url),
           let manifest = try? WFKNativeTemplateManifestCodec.decode(data) else {
            return .empty
        }
        return manifest
    }

    /// The developer checklist of templates the initial Listenify collection
    /// needs. Catalog entries describe what must be exported; they are never
    /// treated as installable templates.
    public static func acquisitionCatalog(bundle: Bundle = .main) -> [WFKNativeTemplateDescriptor] {
        guard let url = findResource(
            named: WFKConstants.templateCatalogResource,
            withExtension: "json",
            in: [WFKConstants.templateManifestsFolder, "Resources/\(WFKConstants.templateManifestsFolder)"],
            bundle: bundle
        ), let data = try? Data(contentsOf: url) else {
            return []
        }
        return decodeCatalog(data)
    }

    public static func decodeCatalog(_ data: Data) -> [WFKNativeTemplateDescriptor] {
        guard let manifest = try? WFKNativeTemplateManifestCodec.decode(data) else { return [] }
        return manifest.templates.map { descriptor in
            var copy = descriptor
            copy.validationStatus = .missingResource
            return copy
        }
    }

    /// Bundled descriptors marked with the `.bundled` source. The manifest is
    /// metadata plus expected checksums; the resolver still verifies the file.
    public static func decodeBundledManifest(_ data: Data) -> [WFKNativeTemplateDescriptor] {
        guard let manifest = try? WFKNativeTemplateManifestCodec.decode(data) else { return [] }
        return manifest.templates.map { descriptor in
            var copy = descriptor
            copy.distributionSource = .bundled
            copy.origin = .bundled
            return copy
        }
    }

    private static func findResource(
        named name: String,
        withExtension ext: String,
        in subdirectories: [String],
        bundle: Bundle
    ) -> URL? {
        for subdirectory in subdirectories {
            if let url = bundle.url(forResource: name, withExtension: ext, subdirectory: subdirectory) {
                return url
            }
        }
        if let url = bundle.url(forResource: name, withExtension: ext) {
            return url
        }
        if let resourceURL = bundle.resourceURL {
            for subdirectory in subdirectories {
                let candidate = resourceURL
                    .appendingPathComponent(subdirectory, isDirectory: true)
                    .appendingPathComponent("\(name).\(ext)")
                if FileManager.default.fileExists(atPath: candidate.path) {
                    return candidate
                }
            }
        }
        return nil
    }
}
