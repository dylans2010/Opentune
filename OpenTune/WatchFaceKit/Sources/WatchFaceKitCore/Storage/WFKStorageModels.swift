import Foundation

/// Persisted store for saved designs and imported native template metadata.
/// Favorites live on each design; settings live in `WFKConfiguration`.
public struct WFKDesignStoreDocument: Codable, Hashable, Sendable {
    public var schemaVersion: Int
    public var updatedAt: Date
    public var designs: [WFKWatchFace]
    public var nativeTemplates: [WFKNativeTemplateDescriptor]

    public init(
        schemaVersion: Int = WFKConstants.storeSchemaVersion,
        updatedAt: Date = Date(),
        designs: [WFKWatchFace] = [],
        nativeTemplates: [WFKNativeTemplateDescriptor] = []
    ) {
        self.schemaVersion = schemaVersion
        self.updatedAt = updatedAt
        self.designs = designs
        self.nativeTemplates = nativeTemplates
    }

    public static let empty = WFKDesignStoreDocument()

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, updatedAt, designs, nativeTemplates
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date(timeIntervalSince1970: 0)
        designs = try c.decodeIfPresent([WFKWatchFace].self, forKey: .designs) ?? []
        nativeTemplates = try c.decodeIfPresent([WFKNativeTemplateDescriptor].self, forKey: .nativeTemplates) ?? []
    }
}

/// Encoding, decoding and normalization for the design store. The store is
/// additive and versioned; unknown newer documents are rejected instead of
/// being overwritten.
public enum WFKDesignStoreCodec {
    public static func decode(from data: Data) throws -> WFKDesignStoreDocument {
        if let version = WFKDesignCodec.schemaVersion(in: data), version > WFKConstants.storeSchemaVersion {
            throw WFKError.corruptedConfiguration("store schema \(version) is newer than supported \(WFKConstants.storeSchemaVersion)")
        }
        do {
            var document = try WFKDesignCodec.decoder().decode(WFKDesignStoreDocument.self, from: data)
            document = try WFKDesignStoreMigrator.migrate(document)
            return normalize(document)
        } catch let error as WFKError {
            throw error
        } catch {
            throw WFKError.corruptedConfiguration("store JSON is invalid")
        }
    }

    public static func encode(_ document: WFKDesignStoreDocument) throws -> Data {
        do {
            return try WFKDesignCodec.encoder().encode(normalize(document))
        } catch {
            throw WFKError.persistenceFailed("store could not be encoded")
        }
    }

    /// Removes duplicate design ids (keeping the newest modification) and
    /// applies the saved-design limit, newest first.
    public static func normalize(_ document: WFKDesignStoreDocument) -> WFKDesignStoreDocument {
        var copy = document
        copy.schemaVersion = WFKConstants.storeSchemaVersion
        var byID: [String: WFKWatchFace] = [:]
        for design in copy.designs {
            if let existing = byID[design.id] {
                if design.modifiedAt >= existing.modifiedAt {
                    byID[design.id] = design
                }
            } else {
                byID[design.id] = design
            }
        }
        copy.designs = byID.values
            .sorted { lhs, rhs in
                if lhs.modifiedAt != rhs.modifiedAt { return lhs.modifiedAt > rhs.modifiedAt }
                return lhs.id < rhs.id
            }
            .prefix(WFKConstants.maxSavedDesigns)
            .map { $0 }
        var templatesByID: [String: WFKNativeTemplateDescriptor] = [:]
        for descriptor in copy.nativeTemplates where WFKPackageValidator.isSafeFileName(descriptor.fileName) {
            templatesByID[descriptor.id] = descriptor
        }
        copy.nativeTemplates = templatesByID.values.sorted { $0.id < $1.id }
        return copy
    }
}

public enum WFKDesignStoreMigrator {
    public static func migrate(_ document: WFKDesignStoreDocument) throws -> WFKDesignStoreDocument {
        guard document.schemaVersion <= WFKConstants.storeSchemaVersion else {
            throw WFKError.corruptedConfiguration("store schema is newer than supported")
        }
        var copy = document
        if copy.schemaVersion < 1 {
            copy.schemaVersion = 1
        }
        copy.designs = try copy.designs.map { design in
            var migrated = try WFKDesignMigrator.migrate(design)
            // Damaged individual designs are kept out of the active list but
            // never block the rest of the store.
            migrated.schemaVersion = WFKConstants.schemaVersion
            return migrated
        }
        return copy
    }
}

/// One queued synchronization change. Durable WatchConnectivity delivery can
/// take time, so changes stay on disk until the other device confirms them.
public struct WFKOutboxEntry: Codable, Hashable, Sendable, Identifiable {
    public enum Operation: String, Codable, Hashable, Sendable {
        case upsertDesign
        case deleteDesign
        case settings
        case favoriteTemplates
        case artwork
    }

    public var id: String
    public var createdAt: Date
    public var operation: Operation
    public var designID: String?
    public var templateID: String?
    public var attempts: Int
    /// Encoded `WFKSyncMessage` bytes. Opaque to Core so the storage model
    /// stays independent of the WatchConnectivity envelope.
    public var payload: Data?

    public init(
        id: String = UUID().uuidString,
        createdAt: Date = Date(),
        operation: Operation,
        designID: String? = nil,
        templateID: String? = nil,
        attempts: Int = 0,
        payload: Data? = nil
    ) {
        self.id = id
        self.createdAt = createdAt
        self.operation = operation
        self.designID = designID
        self.templateID = templateID
        self.attempts = attempts
        self.payload = payload
    }
}

public struct WFKOutboxDocument: Codable, Hashable, Sendable {
    public var schemaVersion: Int
    public var entries: [WFKOutboxEntry]

    public init(schemaVersion: Int = 1, entries: [WFKOutboxEntry] = []) {
        self.schemaVersion = schemaVersion
        self.entries = entries
    }

    public static let empty = WFKOutboxDocument()

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, entries
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        entries = try c.decodeIfPresent([WFKOutboxEntry].self, forKey: .entries) ?? []
    }
}

public enum WFKOutboxCodec {
    public static let maximumEntries = 400

    public static func decode(from data: Data) -> WFKOutboxDocument {
        guard let document = try? WFKDesignCodec.decoder().decode(WFKOutboxDocument.self, from: data) else {
            return .empty
        }
        return document
    }

    public static func encode(_ document: WFKOutboxDocument) -> Data? {
        var copy = document
        if copy.entries.count > maximumEntries {
            copy.entries = Array(copy.entries.suffix(maximumEntries))
        }
        return try? WFKDesignCodec.encoder().encode(copy)
    }
}
