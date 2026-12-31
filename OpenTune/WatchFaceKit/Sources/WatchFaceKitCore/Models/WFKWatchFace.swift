import Foundation

/// Synchronization state of a saved Listenify design. The watch face on the
/// Apple Watch is never represented here: this only tracks whether the
/// Listenify configuration reached the watch and account backup.
public enum WFKDesignSyncState: String, Codable, Hashable, Sendable, CaseIterable {
    case localOnly
    case pending
    case synced
    case failed

    public var title: String {
        switch self {
        case .localOnly: return "On This Device"
        case .pending: return "Waiting to Sync"
        case .synced: return "Synced"
        case .failed: return "Sync Needs Attention"
        }
    }
}

/// How a design was validated when it was saved.
public struct WFKCompatibilityMetadata: Codable, Hashable, Sendable {
    public var minimumWatchOSVersion: String
    public var renderingMode: WFKRenderingMode
    public var validatedModelIdentifiers: [String]
    public var nativeTemplateIdentifier: String?
    public var lastValidatedAt: Date?

    public init(
        minimumWatchOSVersion: String = "9.0",
        renderingMode: WFKRenderingMode = .inAppSimulated,
        validatedModelIdentifiers: [String] = [],
        nativeTemplateIdentifier: String? = nil,
        lastValidatedAt: Date? = nil
    ) {
        self.minimumWatchOSVersion = minimumWatchOSVersion
        self.renderingMode = renderingMode
        self.validatedModelIdentifiers = validatedModelIdentifiers
        self.nativeTemplateIdentifier = nativeTemplateIdentifier
        self.lastValidatedAt = lastValidatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case minimumWatchOSVersion, renderingMode, validatedModelIdentifiers, nativeTemplateIdentifier, lastValidatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        minimumWatchOSVersion = try c.decodeIfPresent(String.self, forKey: .minimumWatchOSVersion) ?? "9.0"
        renderingMode = try c.decodeIfPresent(WFKRenderingMode.self, forKey: .renderingMode) ?? .inAppSimulated
        validatedModelIdentifiers = try c.decodeIfPresent([String].self, forKey: .validatedModelIdentifiers) ?? []
        nativeTemplateIdentifier = try c.decodeIfPresent(String.self, forKey: .nativeTemplateIdentifier)
        lastValidatedAt = try c.decodeIfPresent(Date.self, forKey: .lastValidatedAt)
    }
}

/// A saved Listenify watch face configuration. Saving this design and adding a
/// native watch face to Apple Watch are separate operations.
public struct WFKWatchFace: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var schemaVersion: Int
    public var name: String
    public var templateID: String
    public var createdAt: Date
    public var modifiedAt: Date
    public var style: WFKFaceStyle
    public var complications: [WFKComplicationAssignment]
    public var compatibility: WFKCompatibilityMetadata
    public var isFavorite: Bool
    public var syncState: WFKDesignSyncState
    /// Human-readable template name kept with the design so a face still
    /// displays sensibly if a later version removes its preset.
    public var templateName: String?
    public var revision: Int

    public init(
        id: String = UUID().uuidString,
        schemaVersion: Int = WFKConstants.schemaVersion,
        name: String,
        templateID: String,
        createdAt: Date = Date(),
        modifiedAt: Date = Date(),
        style: WFKFaceStyle,
        complications: [WFKComplicationAssignment] = [],
        compatibility: WFKCompatibilityMetadata = WFKCompatibilityMetadata(),
        isFavorite: Bool = false,
        syncState: WFKDesignSyncState = .localOnly,
        templateName: String? = nil,
        revision: Int = 1
    ) {
        self.id = id
        self.schemaVersion = schemaVersion
        self.name = name
        self.templateID = templateID
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.style = style
        self.complications = complications
        self.compatibility = compatibility
        self.isFavorite = isFavorite
        self.syncState = syncState
        self.templateName = templateName
        self.revision = revision
    }

    private enum CodingKeys: String, CodingKey {
        case id, schemaVersion, name, templateID, createdAt, modifiedAt, style,
             complications, compatibility, isFavorite, syncState, templateName, revision
    }

    /// Additive decoding: designs saved by earlier builds keep loading.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Untitled Face"
        templateID = try c.decodeIfPresent(String.self, forKey: .templateID) ?? ""
        let now = Date()
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? now
        modifiedAt = try c.decodeIfPresent(Date.self, forKey: .modifiedAt) ?? createdAt
        style = try c.decodeIfPresent(WFKFaceStyle.self, forKey: .style) ?? WFKFaceStyle()
        complications = try c.decodeIfPresent([WFKComplicationAssignment].self, forKey: .complications) ?? []
        compatibility = try c.decodeIfPresent(WFKCompatibilityMetadata.self, forKey: .compatibility) ?? WFKCompatibilityMetadata()
        isFavorite = try c.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        syncState = try c.decodeIfPresent(WFKDesignSyncState.self, forKey: .syncState) ?? .localOnly
        templateName = try c.decodeIfPresent(String.self, forKey: .templateName)
        revision = try c.decodeIfPresent(Int.self, forKey: .revision) ?? 1
    }

    public var palette: WFKColorPalette { style.palette }
    public var artwork: WFKArtworkConfiguration { style.artwork }

    /// True only when the face's stored compatibility names a validated native
    /// template. Never derived from a preset name.
    public var supportsNativeInstallation: Bool {
        compatibility.renderingMode == .nativeSystemFace && compatibility.nativeTemplateIdentifier != nil
    }

    public var displayTemplateName: String {
        if let templateName, !templateName.isEmpty { return templateName }
        return WFKPresetCatalog.template(id: templateID)?.displayName ?? "Listenify Face"
    }

    public func assignment(for slot: WFKComplicationSlot) -> WFKComplicationAssignment? {
        complications.assignment(for: slot)
    }

    public mutating func touch(at date: Date = Date()) {
        modifiedAt = date
        revision &+= 1
    }

    /// A copy safe to export or share: no account/library identifiers, no
    /// remote URLs, no favorite/sync flags, and no native installation claim
    /// that only this device's registry can honour.
    public func sanitizedCopyForSharing(issuedAt: Date = Date()) -> WFKWatchFace {
        var copy = self
        copy.name = WFKValidationEngine.sanitizedName(name)
        copy.style.palette.isAutomatic = false
        copy.style.artwork.source = copy.style.artwork.source.redactedForSharing
        copy.style.artwork.reference = copy.style.artwork.reference?.strippedForSharing()
        copy.complications = Array(copy.complications.prefix(WFKConstants.maxComplicationAssignments))
        copy.isFavorite = false
        copy.syncState = .localOnly
        copy.compatibility = WFKCompatibilityMetadata(
            minimumWatchOSVersion: copy.compatibility.minimumWatchOSVersion,
            renderingMode: .inAppSimulated,
            validatedModelIdentifiers: [],
            nativeTemplateIdentifier: nil,
            lastValidatedAt: nil
        )
        copy.modifiedAt = issuedAt
        copy.templateName = copy.templateName ?? WFKPresetCatalog.template(id: copy.templateID)?.displayName
        return copy
    }
}

extension WFKArtworkSource {
    /// Removes library ids and names while keeping the source type, so the
    /// receiving user is asked to pick their own item instead of getting an
    /// identifier from someone else's library.
    public var strippedForSharing: WFKArtworkSource {
        switch self {
        case .song: return .song(id: "")
        case .album: return .album(id: "", name: nil, artist: nil)
        case .artist: return .artist(id: "", name: nil)
        case .playlist: return .playlist(id: "")
        case .customImage(let assetID): return .customImage(assetID: assetID)
        case .generatedPalette(let seed): return .generatedPalette(seed: seed)
        default: return self
        }
    }
}

