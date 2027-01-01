import Foundation

/// Apple Watch face families Listenify can map native templates to. The
/// storage folder groups digital faces under `other` so the on-disk layout
/// matches the distribution catalog.
public enum WFKNativeFaceFamily: String, Codable, CaseIterable, Hashable, Sendable {
    case modular
    case photos
    case analog
    case digital
    case other

    public var title: String {
        switch self {
        case .modular: return "Modular"
        case .photos: return "Photos"
        case .analog: return "Analog"
        case .digital: return "Digital"
        case .other: return "Other"
        }
    }

    /// Sub-folder used under `Resources/NativeTemplates` and the Supabase
    /// storage bucket.
    public var storageDirectory: String {
        switch self {
        case .modular: return "modular"
        case .photos: return "photos"
        case .analog: return "analog"
        case .digital: return "other"
        case .other: return "other"
        }
    }
}

/// Where a template descriptor came from. Lower priority numbers win in the
/// resolver: bundled, then locally cached, then remote distribution, then a
/// template the user imported.
public enum WFKNativeTemplateSource: String, Codable, CaseIterable, Hashable, Sendable {
    case bundled
    case cached
    case remote
    case userImported

    public var title: String {
        switch self {
        case .bundled: return "Included with Listenify"
        case .cached: return "Downloaded Template"
        case .remote: return "Listenify Template Service"
        case .userImported: return "Imported from Watch"
        }
    }

    public var priority: Int {
        switch self {
        case .bundled: return 0
        case .cached: return 1
        case .remote: return 2
        case .userImported: return 3
        }
    }

    public var isLocalResource: Bool { self != .remote }
}

/// Lifecycle of a template in the distribution catalog.
public enum WFKNativeTemplateReleaseStatus: String, Codable, CaseIterable, Hashable, Sendable {
    case draft
    case published
    case deprecated
    case revoked

    public var title: String {
        switch self {
        case .draft: return "Draft"
        case .published: return "Published"
        case .deprecated: return "Deprecated"
        case .revoked: return "Revoked"
        }
    }

    /// Revoked templates are never installed. Draft templates are never
    /// offered to users. Deprecated templates stay usable for existing local
    /// copies but are not preferred over a published version.
    public var isOffered: Bool {
        self == .published || self == .deprecated
    }
}

/// Outcome of checking a template resource on disk or in downloaded bytes.
/// A registry entry with any status other than `.validated` is never offered
/// to ClockKit for installation.
public enum WFKNativeTemplateValidationStatus: String, Codable, CaseIterable, Hashable, Sendable {
    case unvalidated
    case missingResource
    case missingChecksum
    case invalidResource
    case integrityMismatch
    case validated

    public var isValidated: Bool { self == .validated }

    public var title: String {
        switch self {
        case .unvalidated: return "Not Checked Yet"
        case .missingResource: return "Template File Not Available"
        case .missingChecksum: return "Checksum Not Recorded"
        case .invalidResource: return "Not a Valid Watch Face File"
        case .integrityMismatch: return "Integrity Check Failed"
        case .validated: return "Verified"
        }
    }
}

/// Known installation restrictions attached to a template. These never claim
/// hardware compatibility on their own; the ClockKit installer makes the
/// final decision for the connected Apple Watch.
public struct WFKNativeTemplateRestrictions: Codable, Hashable, Sendable {
    /// The template contains third-party complications (for example Listenify
    /// complications). Apple only accepts those from an App Store or TestFlight
    /// build, so development builds cannot install such a face.
    public var requiresAppStoreDistribution: Bool
    /// The template has not been proven on physical hardware yet. Listenify
    /// never presents registration as physical-device validation.
    public var requiresPhysicalDeviceValidation: Bool
    public var notes: [String]

    public init(
        requiresAppStoreDistribution: Bool = false,
        requiresPhysicalDeviceValidation: Bool = true,
        notes: [String] = []
    ) {
        self.requiresAppStoreDistribution = requiresAppStoreDistribution
        self.requiresPhysicalDeviceValidation = requiresPhysicalDeviceValidation
        self.notes = notes
    }

    private enum CodingKeys: String, CodingKey {
        case requiresAppStoreDistribution, requiresPhysicalDeviceValidation, notes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        requiresAppStoreDistribution = try c.decodeIfPresent(Bool.self, forKey: .requiresAppStoreDistribution) ?? false
        requiresPhysicalDeviceValidation = try c.decodeIfPresent(Bool.self, forKey: .requiresPhysicalDeviceValidation) ?? true
        notes = try c.decodeIfPresent([String].self, forKey: .notes) ?? []
    }
}

/// A native `.watchface` template in the Listenify registry.
///
/// The descriptor is metadata only. `validationStatus` records the last
/// actual resource check; the resolver re-checks file availability, checksum,
/// compatibility and distribution rules before any installation is offered.
public struct WFKNativeTemplateDescriptor: Codable, Hashable, Sendable, Identifiable {
    public enum Origin: String, Codable, Hashable, Sendable {
        case bundled
        case downloaded
        case userImported

        public var title: String {
            switch self {
            case .bundled: return "Included with Listenify"
            case .downloaded: return "Downloaded from Listenify"
            case .userImported: return "Imported from Watch"
            }
        }
    }

    public var id: String
    /// Primary preset this package represents, e.g. `com.listenify.face.modular`.
    public var presetID: String
    public var displayName: String
    /// Safe file name (no path separators) inside the template store.
    public var fileName: String
    public var fileSizeBytes: Int64
    public var origin: Origin
    public var validatedAt: Date

    /// Every Listenify preset this template can serve, primary first.
    public var presetIDs: [String]
    public var faceFamily: WFKNativeFaceFamily
    public var resourceVersion: Int
    public var minimumWatchOSVersion: String
    /// `nil` means every recognised Apple Watch model. Unknown models are
    /// accepted and left to the system installer to judge.
    public var supportedModels: [WFKWatchModel]?
    public var supportedComplicationFamilies: [WFKComplicationFamily]
    public var distributionSource: WFKNativeTemplateSource
    /// Lower-case SHA-256 of the exported resource (see
    /// `WFKTemplateIntegrityValidator` for the directory-package digest).
    public var sha256: String?
    public var previewAssetName: String?
    public var customizationCapabilities: [WFKNativeCustomizationCapability]
    public var validationStatus: WFKNativeTemplateValidationStatus
    public var restrictions: WFKNativeTemplateRestrictions
    public var releaseStatus: WFKNativeTemplateReleaseStatus
    public var releaseChannel: String

    public init(
        id: String,
        presetID: String,
        displayName: String,
        fileName: String,
        fileSizeBytes: Int64,
        origin: Origin,
        validatedAt: Date = Date(),
        presetIDs: [String]? = nil,
        faceFamily: WFKNativeFaceFamily = .other,
        resourceVersion: Int = 1,
        minimumWatchOSVersion: String = "9.0",
        supportedModels: [WFKWatchModel]? = nil,
        supportedComplicationFamilies: [WFKComplicationFamily] = [],
        distributionSource: WFKNativeTemplateSource? = nil,
        sha256: String? = nil,
        previewAssetName: String? = nil,
        customizationCapabilities: [WFKNativeCustomizationCapability] = [],
        validationStatus: WFKNativeTemplateValidationStatus = .unvalidated,
        restrictions: WFKNativeTemplateRestrictions = WFKNativeTemplateRestrictions(),
        releaseStatus: WFKNativeTemplateReleaseStatus = .published,
        releaseChannel: String = "production"
    ) {
        self.id = id
        self.presetID = presetID
        self.displayName = displayName
        self.fileName = fileName
        self.fileSizeBytes = fileSizeBytes
        self.origin = origin
        self.validatedAt = validatedAt
        self.presetIDs = WFKNativeTemplateDescriptor.normalizedPresetIDs(primary: presetID, additional: presetIDs)
        self.faceFamily = faceFamily
        self.resourceVersion = resourceVersion
        self.minimumWatchOSVersion = minimumWatchOSVersion
        self.supportedModels = supportedModels
        self.supportedComplicationFamilies = supportedComplicationFamilies
        if let distributionSource {
            self.distributionSource = distributionSource
        } else {
            switch origin {
            case .bundled: self.distributionSource = .bundled
            case .downloaded: self.distributionSource = .cached
            case .userImported: self.distributionSource = .userImported
            }
        }
        self.sha256 = sha256
        self.previewAssetName = previewAssetName
        self.customizationCapabilities = customizationCapabilities
        self.validationStatus = validationStatus
        self.restrictions = restrictions
        self.releaseStatus = releaseStatus
        self.releaseChannel = releaseChannel
    }

    public var allPresetIDs: [String] { presetIDs }

    public func serves(presetID: String) -> Bool {
        presetIDs.contains(presetID) || self.presetID == presetID
    }

    public var minimumWatchOS: WFKVersionComponents {
        WFKVersionComponents(minimumWatchOSVersion)
    }

    public var hasValidChecksum: Bool {
        WFKTemplateIntegrityValidator.normalizeChecksum(sha256) != nil
    }

    public func supports(model: WFKWatchModel) -> Bool {
        guard let supportedModels, !supportedModels.isEmpty else { return true }
        if model == .unknown { return true }
        return supportedModels.contains(model)
    }

    public func with(
        validationStatus: WFKNativeTemplateValidationStatus,
        validatedAt: Date? = nil
    ) -> WFKNativeTemplateDescriptor {
        var copy = self
        copy.validationStatus = validationStatus
        if let validatedAt { copy.validatedAt = validatedAt }
        return copy
    }

    public func with(distributionSource source: WFKNativeTemplateSource, origin: Origin, fileName: String) -> WFKNativeTemplateDescriptor {
        var copy = self
        copy.distributionSource = source
        copy.origin = origin
        copy.fileName = fileName
        return copy
    }

    public func with(checksum: String, fileSizeBytes: Int64) -> WFKNativeTemplateDescriptor {
        var copy = self
        copy.sha256 = checksum
        copy.fileSizeBytes = fileSizeBytes
        return copy
    }

    private static func normalizedPresetIDs(primary: String, additional: [String]?) -> [String] {
        var result: [String] = []
        if !primary.isEmpty { result.append(primary) }
        for value in additional ?? [] where !value.isEmpty && !result.contains(value) {
            result.append(value)
        }
        return result
    }

    private enum CodingKeys: String, CodingKey {
        case id, presetID, displayName, fileName, fileSizeBytes, origin, validatedAt
        case presetIDs, faceFamily, resourceVersion, minimumWatchOSVersion, supportedModels
        case supportedComplicationFamilies, distributionSource, sha256, previewAssetName
        case customizationCapabilities, validationStatus, restrictions, releaseStatus, releaseChannel
    }

    /// Additive decoding: store documents written before the registry existed
    /// (id, presetID, displayName, fileName, fileSizeBytes, origin, validatedAt)
    /// keep loading.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedOrigin = try c.decodeIfPresent(Origin.self, forKey: .origin) ?? .userImported
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        let decodedPresets = try c.decodeIfPresent([String].self, forKey: .presetIDs)
        presetID = try c.decodeIfPresent(String.self, forKey: .presetID)
            ?? decodedPresets?.first
            ?? ""
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? "Listenify Watch Face"
        fileName = try c.decodeIfPresent(String.self, forKey: .fileName) ?? ""
        fileSizeBytes = try c.decodeIfPresent(Int64.self, forKey: .fileSizeBytes) ?? 0
        origin = decodedOrigin
        validatedAt = try c.decodeIfPresent(Date.self, forKey: .validatedAt) ?? Date(timeIntervalSince1970: 0)
        presetIDs = WFKNativeTemplateDescriptor.normalizedPresetIDs(primary: presetID, additional: decodedPresets)
        faceFamily = try c.decodeIfPresent(WFKNativeFaceFamily.self, forKey: .faceFamily) ?? .other
        resourceVersion = try c.decodeIfPresent(Int.self, forKey: .resourceVersion) ?? 1
        minimumWatchOSVersion = try c.decodeIfPresent(String.self, forKey: .minimumWatchOSVersion) ?? "9.0"
        supportedModels = try c.decodeIfPresent([WFKWatchModel].self, forKey: .supportedModels)
        supportedComplicationFamilies = try c.decodeIfPresent([WFKComplicationFamily].self, forKey: .supportedComplicationFamilies) ?? []
        if let decodedSource = try c.decodeIfPresent(WFKNativeTemplateSource.self, forKey: .distributionSource) {
            distributionSource = decodedSource
        } else {
            switch decodedOrigin {
            case .bundled: distributionSource = .bundled
            case .downloaded: distributionSource = .cached
            case .userImported: distributionSource = .userImported
            }
        }
        sha256 = try c.decodeIfPresent(String.self, forKey: .sha256)
        previewAssetName = try c.decodeIfPresent(String.self, forKey: .previewAssetName)
        customizationCapabilities = try c.decodeIfPresent([WFKNativeCustomizationCapability].self, forKey: .customizationCapabilities) ?? []
        validationStatus = try c.decodeIfPresent(WFKNativeTemplateValidationStatus.self, forKey: .validationStatus) ?? .unvalidated
        restrictions = try c.decodeIfPresent(WFKNativeTemplateRestrictions.self, forKey: .restrictions) ?? WFKNativeTemplateRestrictions()
        releaseStatus = try c.decodeIfPresent(WFKNativeTemplateReleaseStatus.self, forKey: .releaseStatus) ?? .published
        releaseChannel = try c.decodeIfPresent(String.self, forKey: .releaseChannel) ?? "production"
    }
}

/// Versioned manifest used for the bundled template catalog, the downloaded
/// template cache index, the acquisition catalog and the remote catalog.
public struct WFKNativeTemplateManifest: Codable, Hashable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var channel: String
    public var generatedAt: Date?
    public var templates: [WFKNativeTemplateDescriptor]

    public init(
        schemaVersion: Int = WFKNativeTemplateManifest.currentSchemaVersion,
        channel: String,
        generatedAt: Date? = nil,
        templates: [WFKNativeTemplateDescriptor] = []
    ) {
        self.schemaVersion = schemaVersion
        self.channel = channel
        self.generatedAt = generatedAt
        self.templates = templates
    }

    public static let empty = WFKNativeTemplateManifest(channel: "bundled")

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, channel, generatedAt, templates
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        channel = try c.decodeIfPresent(String.self, forKey: .channel) ?? "bundled"
        generatedAt = try c.decodeIfPresent(Date.self, forKey: .generatedAt)
        templates = try c.decodeIfPresent([WFKNativeTemplateDescriptor].self, forKey: .templates) ?? []
    }
}

/// JSON codec for template manifests. Dates accept both whole-second ISO-8601
/// (`2027-01-01T00:00:00Z`) and fractional seconds (`…00.000Z`).
public enum WFKNativeTemplateManifestCodec {
    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let raw = try container.decode(String.self)
            if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(raw) {
                return date
            }
            if let date = try? Date.ISO8601FormatStyle().parse(raw) {
                return date
            }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Expected an ISO-8601 date, received \(raw)"
            )
        }
        return decoder
    }

    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(date.formatted(.iso8601))
        }
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes, .prettyPrinted]
        return encoder
    }

    public static func decode(_ data: Data) throws -> WFKNativeTemplateManifest {
        guard let probe = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw WFKError.templateUnavailable("The watch face template manifest is not valid JSON.")
        }
        if let version = probe["schemaVersion"] as? Int, version > WFKNativeTemplateManifest.currentSchemaVersion {
            throw WFKError.templateUnavailable("The watch face template manifest was made by a newer version of Listenify.")
        }
        do {
            return try decoder().decode(WFKNativeTemplateManifest.self, from: data)
        } catch {
            throw WFKError.templateUnavailable("The watch face template manifest could not be read.")
        }
    }

    public static func encode(_ manifest: WFKNativeTemplateManifest) throws -> Data {
        do {
            return try encoder().encode(manifest)
        } catch {
            throw WFKError.persistenceFailed("The watch face template manifest could not be written.")
        }
    }
}

/// Authoritative registry of native template metadata. The registry aggregates
/// descriptors from every source but never decides installability by itself:
/// `WFKNativeTemplateResolver` combines these entries with actual resource
/// availability, integrity checks, device compatibility and distribution rules.
public struct WFKNativeTemplateRegistry: Equatable, Sendable {
    public let descriptors: [WFKNativeTemplateDescriptor]

    public init(descriptors: [WFKNativeTemplateDescriptor] = []) {
        var byKey: [String: WFKNativeTemplateDescriptor] = [:]
        for descriptor in descriptors where !descriptor.id.isEmpty {
            byKey[WFKNativeTemplateRegistry.key(for: descriptor)] = descriptor
        }
        self.descriptors = byKey.values.sorted { lhs, rhs in
            if lhs.id != rhs.id { return lhs.id < rhs.id }
            if lhs.resourceVersion != rhs.resourceVersion { return lhs.resourceVersion > rhs.resourceVersion }
            return lhs.distributionSource.priority < rhs.distributionSource.priority
        }
    }

    public static let empty = WFKNativeTemplateRegistry()

    public var isEmpty: Bool { descriptors.isEmpty }

    public static func key(for descriptor: WFKNativeTemplateDescriptor) -> String {
        "\(descriptor.distributionSource.rawValue)|\(descriptor.id)|v\(descriptor.resourceVersion)|\(descriptor.fileName)"
    }

    public func descriptor(id: String) -> WFKNativeTemplateDescriptor? {
        descriptors
            .filter { $0.id == id }
            .sorted { lhs, rhs in
                if lhs.resourceVersion != rhs.resourceVersion { return lhs.resourceVersion > rhs.resourceVersion }
                return lhs.distributionSource.priority < rhs.distributionSource.priority
            }
            .first
    }

    public func descriptor(id: String, version: Int, source: WFKNativeTemplateSource? = nil) -> WFKNativeTemplateDescriptor? {
        descriptors.first { descriptor in
            descriptor.id == id
                && descriptor.resourceVersion == version
                && (source == nil || descriptor.distributionSource == source)
        }
    }

    /// Every variant registered for a preset, across sources and versions.
    public func descriptors(forPresetID presetID: String) -> [WFKNativeTemplateDescriptor] {
        descriptors.filter { $0.serves(presetID: presetID) }
    }

    public func validatedDescriptors(forPresetID presetID: String) -> [WFKNativeTemplateDescriptor] {
        descriptors(forPresetID: presetID).filter { $0.validationStatus == .validated }
    }

    public func versions(ofTemplateID id: String) -> [Int] {
        Array(Set(descriptors.filter { $0.id == id }.map(\.resourceVersion))).sorted(by: >)
    }

    public func upserting(_ descriptor: WFKNativeTemplateDescriptor) -> WFKNativeTemplateRegistry {
        WFKNativeTemplateRegistry(descriptors: descriptors + [descriptor])
    }

    public func merging(_ additional: [WFKNativeTemplateDescriptor]) -> WFKNativeTemplateRegistry {
        WFKNativeTemplateRegistry(descriptors: descriptors + additional)
    }
}
