import Foundation

/// An image the exporting user chose to embed in a shared Listenify design.
/// Only user-provided artwork is ever embedded; third-party album art is
/// referenced as a placeholder and is never redistributed.
public struct WFKEmbeddedArtwork: Codable, Hashable, Sendable {
    public var data: Data
    /// "image/jpeg" or "image/png" only.
    public var mediaType: String
    public var pixelWidth: Int
    public var pixelHeight: Int

    public init(data: Data, mediaType: String, pixelWidth: Int, pixelHeight: Int) {
        self.data = data
        self.mediaType = mediaType
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }

    public var isValid: Bool {
        (mediaType == "image/jpeg" || mediaType == "image/png")
            && !data.isEmpty
            && data.count <= WFKConstants.maxEmbeddedArtworkBytes
            && pixelWidth > 0 && pixelHeight > 0
            && pixelWidth <= 2048 && pixelHeight <= 2048
    }
}

/// Versioned Listenify share format (`.listenifyface`). This is not an Apple
/// watch face format and is never sent to ClockKit.
public struct WFKDesignSharePackage: Codable, Hashable, Sendable {
    public static let currentSchemaVersion = WFKConstants.schemaVersion

    public var formatIdentifier: String
    public var schemaVersion: Int
    public var exportedAt: Date
    public var design: WFKWatchFace
    public var embeddedArtwork: WFKEmbeddedArtwork?

    public init(
        formatIdentifier: String = WFKConstants.designFormatIdentifier,
        schemaVersion: Int = WFKDesignSharePackage.currentSchemaVersion,
        exportedAt: Date = Date(),
        design: WFKWatchFace,
        embeddedArtwork: WFKEmbeddedArtwork? = nil
    ) {
        self.formatIdentifier = formatIdentifier
        self.schemaVersion = schemaVersion
        self.exportedAt = exportedAt
        self.design = design
        self.embeddedArtwork = embeddedArtwork
    }
}

/// Serializes and migrates Listenify designs and share packages. Schema
/// versions above the current build are rejected so newer files cannot be
/// silently misread.
public enum WFKDesignCodec {
    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private struct SchemaProbe: Codable {
        var schemaVersion: Int?
    }

    public static func schemaVersion(in data: Data) -> Int? {
        (try? decoder().decode(SchemaProbe.self, from: data))?.schemaVersion
    }

    /// Decodes a design, applying additive migrations. Rejects files from a
    /// future schema version and malformed data with `WFKError`.
    public static func decodeDesign(from data: Data) throws -> WFKWatchFace {
        if let version = schemaVersion(in: data), version > WFKConstants.schemaVersion {
            throw WFKError.corruptedConfiguration("design schema \(version) is newer than supported \(WFKConstants.schemaVersion)")
        }
        do {
            let design = try decoder().decode(WFKWatchFace.self, from: data)
            let migrated = try WFKDesignMigrator.migrate(design)
            try WFKValidationEngine.validateStructure(migrated)
            return migrated
        } catch let error as WFKError {
            throw error
        } catch {
            throw WFKError.corruptedConfiguration("design JSON is invalid")
        }
    }

    public static func encodeDesign(_ design: WFKWatchFace) throws -> Data {
        do {
            return try encoder().encode(design)
        } catch {
            throw WFKError.corruptedConfiguration("design could not be encoded")
        }
    }

    /// Decodes and validates a `.listenifyface` package. Never performs I/O,
    /// so it is safe to call on untrusted bytes after the size limit check.
    public static func decodeSharePackage(from data: Data) throws -> WFKDesignSharePackage {
        guard data.count <= WFKConstants.maxDesignFileBytes else {
            throw WFKError.importTooLarge(limitBytes: WFKConstants.maxDesignFileBytes, actualBytes: data.count)
        }
        if let version = schemaVersion(in: data), version > WFKDesignSharePackage.currentSchemaVersion {
            throw WFKError.corruptedConfiguration("share schema \(version) is newer than supported \(WFKDesignSharePackage.currentSchemaVersion)")
        }
        let package: WFKDesignSharePackage
        do {
            package = try decoder().decode(WFKDesignSharePackage.self, from: data)
        } catch {
            throw WFKError.importRejected("share package JSON is invalid")
        }
        guard package.formatIdentifier == WFKConstants.designFormatIdentifier else {
            throw WFKError.importRejected("unexpected format identifier")
        }
        guard package.schemaVersion >= 1, package.schemaVersion <= WFKDesignSharePackage.currentSchemaVersion else {
            throw WFKError.importRejected("unsupported share schema version")
        }
        let design = try WFKDesignMigrator.migrate(package.design)
        try WFKPackageValidator.validateSharePackage(package, design: design)
        var normalized = package
        normalized.design = design
        return normalized
    }

    public static func encodeSharePackage(_ package: WFKDesignSharePackage) throws -> Data {
        let data: Data
        do {
            data = try encoder().encode(package)
        } catch {
            throw WFKError.corruptedConfiguration("share package could not be encoded")
        }
        guard data.count <= WFKConstants.maxDesignFileBytes else {
            throw WFKError.importTooLarge(limitBytes: WFKConstants.maxDesignFileBytes, actualBytes: data.count)
        }
        return data
    }
}

/// Versioned migration entry point. Version 1 is the first shipped schema;
/// later versions add steps here and keep old files readable.
public enum WFKDesignMigrator {
    public static func migrate(_ design: WFKWatchFace) throws -> WFKWatchFace {
        var copy = design
        if copy.schemaVersion > WFKConstants.schemaVersion {
            throw WFKError.corruptedConfiguration("design schema \(copy.schemaVersion) is newer than supported \(WFKConstants.schemaVersion)")
        }
        if copy.schemaVersion < 1 {
            // Pre-versioned records: adopt v1 defaults and trim out-of-range values.
            copy.schemaVersion = 1
            copy.style.artwork.crop = copy.style.artwork.crop.clamped()
            copy.style.artwork.position = copy.style.artwork.position.clamped()
            copy.style.palette = copy.style.palette.ensuringContrast()
        }
        copy.name = WFKValidationEngine.sanitizedName(copy.name)
        copy.complications = Array(copy.complications.prefix(WFKConstants.maxComplicationAssignments))
        return copy
    }
}
