import Foundation
import AEFoundation

// MARK: - Sidecar manifest

/// A compact JSON manifest (`.aesidecar`) used when a track must not be re-containerized.
///
/// The default policy for lossy downloads is a sidecar plus cached blobs, never a large `.ae`
/// container. The manifest is additive: unknown fields survive decoding via `custom` and missing
/// fields receive defaults.
public struct AESidecarManifest: Codable, Sendable, Hashable {
    public static let currentSchemaVersion = 1
    public static let fileExtension = "aesidecar"

    public var schemaVersion: Int
    public var contentDigest: String
    public var analysisVersion: String
    public var profileSchemaVersion: Int
    public var invalidationKey: String
    public var optimizationState: AEOptimizationState
    public var provenance: AESourceProvenance?
    public var metrics: AEAnalysisMetrics?
    public var loudness: AELoudnessDescriptor?
    public var transition: AETransitionCueDescriptor?
    public var createdAt: Date
    public var updatedAt: Date
    public var notes: [String]
    public var custom: [String: String]

    public init(
        schemaVersion: Int = AESidecarManifest.currentSchemaVersion,
        contentDigest: String,
        analysisVersion: String = AEVersionInfo.analysisVersion,
        profileSchemaVersion: Int = AEVersionInfo.profileSchemaVersion,
        invalidationKey: String,
        optimizationState: AEOptimizationState = .notAnalyzed,
        provenance: AESourceProvenance? = nil,
        metrics: AEAnalysisMetrics? = nil,
        loudness: AELoudnessDescriptor? = nil,
        transition: AETransitionCueDescriptor? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        notes: [String] = [],
        custom: [String: String] = [:]
    ) {
        self.schemaVersion = schemaVersion
        self.contentDigest = contentDigest
        self.analysisVersion = analysisVersion
        self.profileSchemaVersion = profileSchemaVersion
        self.invalidationKey = invalidationKey
        self.optimizationState = optimizationState
        self.provenance = provenance
        self.metrics = metrics
        self.loudness = loudness
        self.transition = transition
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.notes = notes
        self.custom = custom
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, contentDigest, analysisVersion, profileSchemaVersion, invalidationKey
        case optimizationState, provenance, metrics, loudness, transition
        case createdAt, updatedAt, notes, custom
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        contentDigest = try container.decodeIfPresent(String.self, forKey: .contentDigest) ?? ""
        analysisVersion = try container.decodeIfPresent(String.self, forKey: .analysisVersion) ?? AEVersionInfo.analysisVersion
        profileSchemaVersion = try container.decodeIfPresent(Int.self, forKey: .profileSchemaVersion) ?? AEVersionInfo.profileSchemaVersion
        invalidationKey = try container.decodeIfPresent(String.self, forKey: .invalidationKey) ?? ""
        optimizationState = try container.decodeIfPresent(AEOptimizationState.self, forKey: .optimizationState) ?? .notAnalyzed
        provenance = try container.decodeIfPresent(AESourceProvenance.self, forKey: .provenance)
        metrics = try container.decodeIfPresent(AEAnalysisMetrics.self, forKey: .metrics)
        loudness = try container.decodeIfPresent(AELoudnessDescriptor.self, forKey: .loudness)
        transition = try container.decodeIfPresent(AETransitionCueDescriptor.self, forKey: .transition)
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date(timeIntervalSince1970: 0)
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
        notes = try container.decodeIfPresent([String].self, forKey: .notes) ?? []
        custom = try container.decodeIfPresent([String: String].self, forKey: .custom) ?? [:]
    }

    /// The invalidation key that must be stored with every profile.
    public static func makeInvalidationKey(
        contentDigest: String,
        analysisVersion: String = AEVersionInfo.analysisVersion,
        profileSchemaVersion: Int = AEVersionInfo.profileSchemaVersion,
        formatSpecVersion: String = AEVersionInfo.containerSpecVersion,
        settingsDigest: String
    ) -> String {
        let material = [
            contentDigest.lowercased(),
            analysisVersion,
            String(profileSchemaVersion),
            formatSpecVersion,
            settingsDigest.lowercased(),
        ].joined(separator: "|")
        return AESHA256.hexDigest(material)
    }

    public func validated() throws(AEError) -> AESidecarManifest {
        guard schemaVersion <= Self.currentSchemaVersion else {
            throw .unsupported("Sidecar schema \(schemaVersion) is newer than this build.")
        }
        guard contentDigest.utf8.count == 64, AEHex.decode(contentDigest) != nil else {
            throw .malformed("Sidecar content digest must be 64 hex characters.")
        }
        guard invalidationKey.utf8.count == 64, AEHex.decode(invalidationKey) != nil else {
            throw .malformed("Sidecar invalidation key must be 64 hex characters.")
        }
        guard notes.count <= 1_000, custom.count <= 1_000 else {
            throw .limit("Sidecar metadata exceeds its caps.")
        }
        return self
    }

    public func encoded() throws(AEError) -> Data {
        _ = try validated()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        do {
            return try encoder.encode(self)
        } catch {
            throw AEError(code: .internalFailure, message: "Unable to encode the sidecar manifest.")
        }
    }

    public static func decode(_ data: Data) throws(AEError) -> AESidecarManifest {
        guard data.count <= 1 * 1024 * 1024 else {
            throw .limit("Sidecar manifest exceeds 1 MB.")
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            let manifest = try decoder.decode(AESidecarManifest.self, from: data)
            return try manifest.validated()
        } catch let error as AEError {
            throw error
        } catch {
            throw AEError(code: .malformedContainer, message: "Sidecar manifest is not valid JSON.")
        }
    }

    public func write(to url: URL, overwrite: Bool = true) throws(AEError) {
        let data = try encoded()
        let directory = url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw .io("Unable to create the sidecar folder.", url: directory)
        }
        let temporary = directory.appendingPathComponent(".\(url.lastPathComponent).tmp-\(UUID().uuidString)")
        do {
            try data.write(to: temporary, options: [.atomic])
            if FileManager.default.fileExists(atPath: url.path), !overwrite {
                try? FileManager.default.removeItem(at: temporary)
                throw AEError(code: .ioFailure, message: "Sidecar exists; pass overwrite to replace it.")
            }
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
        } catch let error as AEError {
            throw error
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw .io("Unable to write the sidecar manifest.", url: url)
        }
    }

    public static func read(from url: URL) throws(AEError) -> AESidecarManifest {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw .io("Unable to read the sidecar manifest.", url: url)
        }
        return try decode(data)
    }
}
