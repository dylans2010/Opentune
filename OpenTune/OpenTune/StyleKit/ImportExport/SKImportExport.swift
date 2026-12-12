import Foundation
import UniformTypeIdentifiers

// MARK: - .listenifystyle document
//
// Versioned, declarative format: JSON envelope { schemaVersion, format,
// profile, metadata, assets }. No executable content ever; the validator
// rejects dangerous keys before decoding.

extension UTType {
    static let listenifyStyle = UTType(exportedAs: "com.listenify.style", conformingTo: .json)
}

struct SKStyleFileMetadata: Codable, Hashable, Sendable {
    var author: String = ""
    var styleDescription: String = ""
    var createdAt: Date?
    var modifiedAt: Date?
    var platforms: [String] = ["ios"]
    var requiredCapabilities: [String] = []
    var app: String = "Listenify"
    var minAppVersion: String?
}

/// Embedded asset: safe filename + base64 payload.
struct SKStyleAsset: Codable, Hashable, Sendable {
    var name: String
    var mediaType: String
    var dataBase64: String
}

struct SKStyleFile: Codable, Sendable {
    static let formatIdentifier = "listenifystyle"
    static let currentSchema = 1

    var format: String = SKStyleFile.formatIdentifier
    var schemaVersion: Int = SKStyleFile.currentSchema
    var profile: SKStyleProfile
    var metadata: SKStyleFileMetadata = SKStyleFileMetadata()
    var assets: [SKStyleAsset] = []

    init(profile: SKStyleProfile, metadata: SKStyleFileMetadata = SKStyleFileMetadata(), assets: [SKStyleAsset] = []) {
        self.profile = profile
        self.metadata = metadata
        self.assets = assets
    }
}

// MARK: - Import / export engine

@MainActor
@Observable
final class SKImportExportEngine {
    static let shared = SKImportExportEngine()

    private(set) var lastImportedName: String?
    private(set) var lastError: String?

    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    private init() {}

    // MARK: Export

    func exportData(profile: SKStyleProfile, includeAssets: Bool = true) throws -> Data {
        var file = SKStyleFile(profile: profile)
        file.metadata.author = profile.author
        file.metadata.styleDescription = profile.styleDescription
        file.metadata.createdAt = profile.createdAt
        file.metadata.modifiedAt = profile.modifiedAt
        if includeAssets {
            file.assets = try collectAssets(for: profile)
        }
        return try encoder.encode(file)
    }

    func export(profile: SKStyleProfile, to url: URL) throws {
        let data = try exportData(profile: profile)
        try data.write(to: url, options: .atomic)
    }

    private func collectAssets(for profile: SKStyleProfile) throws -> [SKStyleAsset] {
        var assets: [SKStyleAsset] = []
        let fm = FileManager.default
        for font in profile.typography.customFonts {
            let url = SKConfigurationStore.fontsURL.appendingPathComponent(font.fileName)
            guard let data = try? Data(contentsOf: url) else { continue }
            try SKValidationEngine.validateAsset(data: data, named: font.fileName)
            _ = fm
            assets.append(SKStyleAsset(name: font.fileName, mediaType: "font/ttf", dataBase64: data.base64EncodedString()))
        }
        return assets
    }

    // MARK: Import

    /// Imports a `.listenifystyle` document. Throws SKValidationError for
    /// unrecoverable problems; sanitizes everything recoverable.
    @discardableResult
    func importData(_ data: Data) throws -> SKStyleProfile {
        guard data.count <= SKValidationEngine.maxFileBytes else {
            throw SKValidationError.assetTooLarge(path: "file", limit: SKValidationEngine.maxFileBytes)
        }
        // Reject obviously non-JSON / executable payloads before decoding.
        guard let first = data.first, first == UInt8(ascii: "{") else {
            throw SKValidationError.malformedFile
        }

        // Peek at the schema/format before decoding the profile.
        struct Envelope: Decodable { var format: String?; var schemaVersion: Int? }
        let envelope = try decoder.decode(Envelope.self, from: data)
        guard envelope.format == nil || envelope.format == SKStyleFile.formatIdentifier else {
            throw SKValidationError.malformedFile
        }
        let schema = envelope.schemaVersion ?? 1
        guard schema <= SKStyleFile.currentSchema else {
            throw SKValidationError.unsupportedSchema(found: schema, supported: SKStyleFile.currentSchema)
        }

        let file = try decoder.decode(SKStyleFile.self, from: data)

        // Install validated assets first so the profile's font references resolve.
        for asset in file.assets {
            guard let payload = Data(base64Encoded: asset.dataBase64) else {
                throw SKValidationError.malformedFile
            }
            try SKValidationEngine.validateAsset(data: payload, named: asset.name)
            try installAsset(payload, named: asset.name)
        }

        var profile = file.profile
        let issues = SKValidationEngine.validate(&profile)
        let errors = issues.filter { $0.severity == .error }
        if !errors.isEmpty {
            throw SKValidationError.unsafePath(path: errors.map(\.path).joined(separator: ", "))
        }

        let saved = SKStyleManager.shared.importProfile(profile)
        lastImportedName = saved.name
        return saved
    }

    @discardableResult
    func importStyle(from url: URL) throws -> SKStyleProfile {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        return try importData(data)
    }

    private func installAsset(_ data: Data, named name: String) throws {
        let ext = (name as NSString).pathExtension.lowercased()
        let isFont = ["ttf", "otf", "ttc"].contains(ext)
        let directory = isFont ? SKConfigurationStore.fontsURL : SKConfigurationStore.assetsURL
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent(name)
        try data.write(to: destination, options: .atomic)
        if isFont {
            _ = try? SKTypographyEngine.shared.importFont(from: destination)
        }
    }
}
