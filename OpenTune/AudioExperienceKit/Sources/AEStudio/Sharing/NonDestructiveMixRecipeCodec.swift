import Foundation
import AEFoundation

// MARK: - Recipe

/// A copyright-safe mix recipe: content identity plus mixer settings, never audio.
public struct AEMixRecipe: Codable, Sendable, Hashable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var name: String
    public var contentFingerprint: String
    public var stems: [AEStemMixSettings]
    public var exportedAt: Date

    public init(
        schemaVersion: Int = AEMixRecipe.currentSchemaVersion,
        name: String,
        contentFingerprint: String,
        stems: [AEStemMixSettings],
        exportedAt: Date = Date()
    ) {
        self.schemaVersion = schemaVersion
        self.name = name
        self.contentFingerprint = contentFingerprint
        self.stems = stems
        self.exportedAt = exportedAt
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, name, contentFingerprint, stems, exportedAt
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Mix Recipe"
        contentFingerprint = try c.decodeIfPresent(String.self, forKey: .contentFingerprint) ?? ""
        stems = try c.decodeIfPresent([AEStemMixSettings].self, forKey: .stems) ?? []
        exportedAt = try c.decodeIfPresent(Date.self, forKey: .exportedAt) ?? Date()
    }

    public var isSupported: Bool { schemaVersion <= Self.currentSchemaVersion }
}

// MARK: - Codec

/// JSON recipe codec for OpenShare and device sync.
///
/// Importing requires a matching content fingerprint, so a recipe can never be applied to a
/// different recording than the one it was authored against.
public enum AEMixRecipeCodec {

    public static func encode(_ recipe: AEMixRecipe) throws(AEError) -> Data {
        guard !recipe.contentFingerprint.isEmpty else {
            throw AEError(code: .invalidArgument, message: "A mix recipe needs a content fingerprint.")
        }
        guard recipe.isSupported else {
            throw AEError(code: .unsupportedFormat, message: "Mix recipe schema \(recipe.schemaVersion) is not supported.")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        do { return try encoder.encode(recipe) }
        catch { throw AEError(code: .internalFailure, message: "Unable to encode the mix recipe.") }
    }

    public static func decode(_ data: Data) throws(AEError) -> AEMixRecipe {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let recipe: AEMixRecipe
        do { recipe = try decoder.decode(AEMixRecipe.self, from: data) }
        catch { throw AEError(code: .malformedContainer, message: "The mix recipe is not valid JSON.") }
        guard recipe.isSupported else {
            throw AEError(code: .unsupportedFormat, message: "Mix recipe schema \(recipe.schemaVersion) is not supported.")
        }
        return recipe
    }

    public static func decode(_ data: Data, matching fingerprint: String) throws(AEError) -> AEMixRecipe {
        let recipe = try decode(data)
        guard recipe.contentFingerprint.caseInsensitiveCompare(fingerprint) == .orderedSame else {
            throw AEError(
                code: .verificationFailed,
                message: "This recipe was authored for different audio content."
            )
        }
        return recipe
    }

    public static func write(_ recipe: AEMixRecipe, to url: URL) throws(AEError) {
        let data = try encode(recipe)
        do { try data.write(to: url, options: [.atomic]) }
        catch { throw AEError(code: .ioFailure, message: "Unable to write the mix recipe.", context: ["reason": "\(error)"]) }
    }

    public static func read(from url: URL) throws(AEError) -> AEMixRecipe {
        guard let data = try? Data(contentsOf: url) else {
            throw AEError(code: .notFound, message: "The mix recipe could not be read.")
        }
        return try decode(data)
    }
}
