import Foundation
import AEFoundation

// MARK: - Preset

/// A saved per-song stem mix. Presets never contain audio.
public struct AEMixPreset: Codable, Sendable, Hashable, Identifiable {
    public var schemaVersion: Int
    public var id: String
    public var name: String
    public var contentFingerprint: String
    public var stems: [AEStemMixSettings]
    public var createdAt: Date

    public init(
        schemaVersion: Int = 1,
        id: String = UUID().uuidString,
        name: String,
        contentFingerprint: String,
        stems: [AEStemMixSettings],
        createdAt: Date = Date()
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.name = name
        self.contentFingerprint = contentFingerprint
        self.stems = stems
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, id, name, contentFingerprint, stems, createdAt
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Preset"
        contentFingerprint = try c.decodeIfPresent(String.self, forKey: .contentFingerprint) ?? ""
        stems = try c.decodeIfPresent([AEStemMixSettings].self, forKey: .stems) ?? []
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }
}

// MARK: - Store

/// Atomic, per-content preset store under the app's Application Support hierarchy.
///
/// Only fingerprints and preset identifiers become file names, and both are sanitized so a crafted
/// identifier can never traverse out of the directory.
public actor AEMixPresetStore {
    public let directory: URL
    private let fileManager: FileManager

    public init(directory: URL, fileManager: FileManager = .default) {
        self.directory = directory
        self.fileManager = fileManager
    }

    public func save(_ preset: AEMixPreset) throws(AEError) {
        guard !preset.contentFingerprint.isEmpty else {
            throw AEError(code: .invalidArgument, message: "A preset needs a content fingerprint.")
        }
        try ensureDirectory()
        let data = try encode(preset)
        let url = fileURL(for: preset)
        do {
            try data.write(to: url, options: [.atomic])
        } catch {
            throw AEError(code: .ioFailure, message: "Unable to write the mix preset.", context: ["reason": "\(error)"])
        }
    }

    public func presets(for fingerprint: String) throws(AEError) -> [AEMixPreset] {
        try ensureDirectory()
        let files: [URL]
        do { files = try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) } catch { throw AEError(code: .ioFailure, message: "Unable to list mix presets.") }
        var presets: [AEMixPreset] = []
        for url in files where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url) else { continue }
            guard let preset = try? JSONDecoder().decode(AEMixPreset.self, from: data) else { continue }
            if preset.contentFingerprint == fingerprint { presets.append(preset) }
        }
        return presets.sorted { $0.createdAt > $1.createdAt }
    }

    public func delete(id: String, fingerprint: String) throws(AEError) {
        try ensureDirectory()
        let preset = AEMixPreset(id: id, name: "", contentFingerprint: fingerprint, stems: [])
        let url = fileURL(for: preset)
        guard fileManager.fileExists(atPath: url.path) else {
            throw AEError(code: .notFound, message: "No preset \(id) for this content.")
        }
        do {
            try fileManager.removeItem(at: url)
        } catch {
            throw AEError(code: .ioFailure, message: "Unable to delete the mix preset.", context: ["reason": "\(error)"])
        }
    }

    public func totalBytes() throws(AEError) -> Int64 {
        try ensureDirectory()
        let files: [URL]
        do { files = try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey]) } catch { throw AEError(code: .ioFailure, message: "Unable to list mix presets.") }
        return files.reduce(0) { partial, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return partial + Int64(size)
        }
    }

    // MARK: Internals

    private func ensureDirectory() throws(AEError) {
        guard !fileManager.fileExists(atPath: directory.path) else { return }
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw AEError(code: .ioFailure, message: "Unable to create the preset directory.", context: ["reason": "\(error)"])
        }
    }

    private func encode(_ preset: AEMixPreset) throws(AEError) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        do { return try encoder.encode(preset) }
        catch { throw AEError(code: .internalFailure, message: "Unable to encode the mix preset.") }
    }

    private func fileURL(for preset: AEMixPreset) -> URL {
        let fingerprint = sanitize(preset.contentFingerprint)
        let identifier = sanitize(preset.id)
        return directory.appendingPathComponent("\(fingerprint)-\(identifier).json")
    }

    private func sanitize(_ value: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        let scalars = value.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let cleaned = String(scalars)
        return String(cleaned.prefix(96))
    }
}
