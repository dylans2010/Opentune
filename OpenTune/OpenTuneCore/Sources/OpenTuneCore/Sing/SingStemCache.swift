import Foundation
#if canImport(AVFoundation)
import AVFoundation
#endif

public struct SingReadyEntry: Hashable, Sendable, Identifiable {
    public var id: String { videoId }
    public let videoId: String
    public let modelID: SingModelID
    public let durationSeconds: Double
    public let createdAt: Date
    public let lastUsedAt: Date

    public init(
        videoId: String,
        modelID: SingModelID,
        durationSeconds: Double,
        createdAt: Date,
        lastUsedAt: Date
    ) {
        self.videoId = videoId
        self.modelID = modelID
        self.durationSeconds = durationSeconds
        self.createdAt = createdAt
        self.lastUsedAt = lastUsedAt
    }
}

public actor SingStemCache: FeatureCacheParticipant {
    public static let shared = SingStemCache()

    private struct Manifest: Codable {
        var videoId: String
        var sourceSHA256Hex: String
        var sourceSizeBytes: Int64
        var sourceIsEphemeral: Bool
        var modelID: SingModelID
        var pipelineRevision: Int
        var sampleRate: Double
        var durationSeconds: Double
        var createdAt: Date
        var lastUsedAt: Date

        private enum CodingKeys: String, CodingKey {
            case videoId, sourceSHA256Hex, sourceSizeBytes, sourceIsEphemeral, modelID
            case pipelineRevision, sampleRate, durationSeconds, createdAt, lastUsedAt
        }

        init(
            videoId: String, sourceSHA256Hex: String, sourceSizeBytes: Int64,
            sourceIsEphemeral: Bool, modelID: SingModelID, pipelineRevision: Int,
            sampleRate: Double, durationSeconds: Double, createdAt: Date, lastUsedAt: Date
        ) {
            self.videoId = videoId
            self.sourceSHA256Hex = sourceSHA256Hex
            self.sourceSizeBytes = sourceSizeBytes
            self.sourceIsEphemeral = sourceIsEphemeral
            self.modelID = modelID
            self.pipelineRevision = pipelineRevision
            self.sampleRate = sampleRate
            self.durationSeconds = durationSeconds
            self.createdAt = createdAt
            self.lastUsedAt = lastUsedAt
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            videoId = try c.decode(String.self, forKey: .videoId)
            sourceSHA256Hex = try c.decode(String.self, forKey: .sourceSHA256Hex)
            sourceSizeBytes = try c.decode(Int64.self, forKey: .sourceSizeBytes)
            sourceIsEphemeral = try c.decodeIfPresent(Bool.self, forKey: .sourceIsEphemeral) ?? false
            modelID = try c.decode(SingModelID.self, forKey: .modelID)
            pipelineRevision = try c.decode(Int.self, forKey: .pipelineRevision)
            sampleRate = try c.decode(Double.self, forKey: .sampleRate)
            durationSeconds = try c.decode(Double.self, forKey: .durationSeconds)
            createdAt = try c.decode(Date.self, forKey: .createdAt)
            lastUsedAt = try c.decode(Date.self, forKey: .lastUsedAt)
        }
    }

    public static let pipelineRevision = 3

    private static let vocalsCompressedFileName = "vocals.m4a"
    private static let instrumentalCompressedFileName = "instrumental.m4a"
    private static let vocalsPCMFileName = "vocals.wav"
    private static let instrumentalPCMFileName = "instrumental.wav"
    private static let manifestFileName = "manifest.json"

    private let directory: URL

    public init(baseDirectory: URL? = nil) {
        let base = baseDirectory ?? FeatureCacheDirectory.url("Sing")
        self.directory = base.appendingPathComponent("SingStems", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    public func stems(for videoId: String, sourceURL: URL, modelID: SingModelID? = nil) async -> SingSeparatedStems? {
        await stems(videoId: videoId, sourceURL: sourceURL, modelID: modelID, validateSource: true)
    }

    /// Ephemeral stream inputs are deleted as soon as separation finishes, so
    /// preparation uses this existence check before downloading another copy.
    public func cachedStems(for videoId: String, modelID: SingModelID? = nil) async -> SingSeparatedStems? {
        await stems(videoId: videoId, sourceURL: nil, modelID: modelID, validateSource: false)
    }

    private func stems(videoId: String, sourceURL: URL?, modelID: SingModelID?, validateSource: Bool) async -> SingSeparatedStems? {
        guard SingBackendAuthorization.shared.allowsLegacyModelAccess("SingStemCache.read") else { return nil }
        let folder = directory.appendingPathComponent(videoId, isDirectory: true)
        let manifestURL = folder.appendingPathComponent(Self.manifestFileName)
        guard let data = try? Data(contentsOf: manifestURL),
              let manifest = try? JSONDecoder().decode(Manifest.self, from: data),
              manifest.pipelineRevision == Self.pipelineRevision,
              manifest.videoId == videoId,
              modelID == nil || manifest.modelID == modelID else {
            return nil
        }
        guard let vocalsURL = Self.existingStemURL(in: folder, compressedName: Self.vocalsCompressedFileName, pcmName: Self.vocalsPCMFileName),
              let instrumentalURL = Self.existingStemURL(in: folder, compressedName: Self.instrumentalCompressedFileName, pcmName: Self.instrumentalPCMFileName) else {
            return nil
        }
        var sourceHash = manifest.sourceSHA256Hex
        if validateSource, !manifest.sourceIsEphemeral {
            guard let sourceURL,
                  let sourceSize = (try? FileManager.default.attributesOfItem(atPath: sourceURL.path)[.size] as? Int64),
                  sourceSize == manifest.sourceSizeBytes,
                  let hash = await Task.detached(operation: { SingSHA256.hashFile(at: sourceURL) }).value,
                  hash.lowercased() == manifest.sourceSHA256Hex.lowercased() else { return nil }
            sourceHash = hash
        }
        var updated = manifest
        updated.lastUsedAt = Date()
        if let encoded = try? JSONEncoder().encode(updated) {
            try? encoded.write(to: manifestURL, options: .atomic)
        }
        return SingSeparatedStems(
            videoId: videoId, vocalsURL: vocalsURL, instrumentalURL: instrumentalURL,
            modelID: manifest.modelID, sourceSHA256Hex: sourceHash,
            durationSeconds: manifest.durationSeconds, sampleRate: manifest.sampleRate
        )
    }

    public func store(
        videoId: String,
        sourceURL: URL,
        modelID: SingModelID,
        sampleRate: Double,
        durationSeconds: Double,
        vocalsTempURL: URL,
        instrumentalTempURL: URL,
        sourceIsEphemeral: Bool = false
    ) async throws -> SingSeparatedStems {
        guard SingBackendAuthorization.shared.allowsLegacyModelAccess("SingStemCache.store") else {
            throw SingError.modelNotConfigured("The legacy Sing engine is disabled while Listenify Engine is enabled.")
        }
        guard let sourceHash = await Task.detached(operation: { SingSHA256.hashFile(at: sourceURL) }).value else {
            throw SingError.noLocalFile
        }
        let sourceSize = (try? FileManager.default.attributesOfItem(atPath: sourceURL.path)[.size] as? Int64) ?? -1
        let folder = directory.appendingPathComponent(videoId, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let compressedVocalsURL = folder.appendingPathComponent(Self.vocalsCompressedFileName)
        let compressedInstrumentalURL = folder.appendingPathComponent(Self.instrumentalCompressedFileName)
        let pcmVocalsURL = folder.appendingPathComponent(Self.vocalsPCMFileName)
        let pcmInstrumentalURL = folder.appendingPathComponent(Self.instrumentalPCMFileName)
        var vocalsURL = compressedVocalsURL
        var instrumentalURL = compressedInstrumentalURL
        for url in [compressedVocalsURL, compressedInstrumentalURL, pcmVocalsURL, pcmInstrumentalURL] {
            try? FileManager.default.removeItem(at: url)
        }
        if #available(iOS 18.0, macOS 15.0, *), Self.canCompressStems {
            do {
                try await Self.compressStem(from: vocalsTempURL, to: compressedVocalsURL)
                try await Self.compressStem(from: instrumentalTempURL, to: compressedInstrumentalURL)
                try? FileManager.default.removeItem(at: vocalsTempURL)
                try? FileManager.default.removeItem(at: instrumentalTempURL)
            } catch {
                // Never lose a finished separation because compression failed;
                // the uncompressed fallback still works and remains cache-pruned.
                try? FileManager.default.removeItem(at: compressedVocalsURL)
                try? FileManager.default.removeItem(at: compressedInstrumentalURL)
                vocalsURL = pcmVocalsURL
                instrumentalURL = pcmInstrumentalURL
                try FileManager.default.moveItem(at: vocalsTempURL, to: pcmVocalsURL)
                try FileManager.default.moveItem(at: instrumentalTempURL, to: pcmInstrumentalURL)
            }
        } else {
            vocalsURL = pcmVocalsURL
            instrumentalURL = pcmInstrumentalURL
            try FileManager.default.moveItem(at: vocalsTempURL, to: pcmVocalsURL)
            try FileManager.default.moveItem(at: instrumentalTempURL, to: pcmInstrumentalURL)
        }
        let manifest = Manifest(
            videoId: videoId, sourceSHA256Hex: sourceHash, sourceSizeBytes: sourceSize,
            sourceIsEphemeral: sourceIsEphemeral,
            modelID: modelID, pipelineRevision: Self.pipelineRevision,
            sampleRate: sampleRate, durationSeconds: durationSeconds,
            createdAt: Date(), lastUsedAt: Date()
        )
        if let encoded = try? JSONEncoder().encode(manifest) {
            try? encoded.write(to: folder.appendingPathComponent(Self.manifestFileName), options: .atomic)
        }
        await pruneIfNeeded()
        NotificationCenter.default.post(
            name: .singStemsDidBecomeReady,
            object: nil,
            userInfo: ["videoId": videoId, "modelID": modelID.rawValue]
        )
        return SingSeparatedStems(
            videoId: videoId, vocalsURL: vocalsURL, instrumentalURL: instrumentalURL,
            modelID: modelID, sourceSHA256Hex: sourceHash,
            durationSeconds: durationSeconds, sampleRate: sampleRate
        )
    }

    public func remove(videoId: String) {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(videoId, isDirectory: true))
    }

    public func removeAll() {
        guard let entries = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        for entry in entries { try? FileManager.default.removeItem(at: entry) }
    }

    public func totalSizeBytes() -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: directory, includingPropertiesForKeys: [.fileSizeKey]
        ) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    public func entryCount() -> Int {
        (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil))?.count ?? 0
    }

    /// Every song whose separated stems exist on disk for a usable model, newest
    /// use first. Used by the Ready list in Sing settings.
    public func readyEntries(modelID: SingModelID? = nil) -> [SingReadyEntry] {
        guard SingBackendAuthorization.shared.allowsLegacyModelAccess("SingStemCache.readyEntries") else { return [] }
        guard let folders = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return [] }
        var entries: [SingReadyEntry] = []
        for folder in folders {
            let url = folder.appendingPathComponent(Self.manifestFileName)
            guard let data = try? Data(contentsOf: url),
                  let manifest = try? JSONDecoder().decode(Manifest.self, from: data),
                  manifest.pipelineRevision == Self.pipelineRevision,
                  modelID == nil || manifest.modelID == modelID else { continue }
            guard Self.existingStemURL(in: folder, compressedName: Self.vocalsCompressedFileName, pcmName: Self.vocalsPCMFileName) != nil,
                  Self.existingStemURL(in: folder, compressedName: Self.instrumentalCompressedFileName, pcmName: Self.instrumentalPCMFileName) != nil else { continue }
            entries.append(SingReadyEntry(
                videoId: manifest.videoId,
                modelID: manifest.modelID,
                durationSeconds: manifest.durationSeconds,
                createdAt: manifest.createdAt,
                lastUsedAt: manifest.lastUsedAt
            ))
        }
        entries.sort { $0.lastUsedAt > $1.lastUsedAt }
        return entries
    }

    private func pruneIfNeeded() async {
        guard let folders = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        for folder in folders {
            let url = folder.appendingPathComponent(Self.manifestFileName)
            guard let data = try? Data(contentsOf: url),
                  let manifest = try? JSONDecoder().decode(Manifest.self, from: data) else { continue }
            if manifest.pipelineRevision != Self.pipelineRevision {
                try? FileManager.default.removeItem(at: folder)
            }
        }
    }

    public nonisolated var cacheID: String { "sing.stems" }
    public nonisolated var cacheDisplayName: String { "Sing Stems" }

    public func cacheMetrics() async -> FeatureCacheMetrics {
        FeatureCacheMetrics(
            id: cacheID,
            displayName: cacheDisplayName,
            diskBytes: totalSizeBytes(),
            diskEntries: entryCount()
        )
    }

    public func purgeCacheMemory() async {}

    public func clearCache() async {
        removeAll()
    }

    public func pruneCache() async {
        await pruneIfNeeded()
    }


    #if canImport(AVFoundation)
    #if os(iOS)
    private static var canCompressStems: Bool { true }
    #else
    private static var canCompressStems: Bool { false }
    #endif

    private static func compressStem(from sourceURL: URL, to outputURL: URL) async throws {
        let asset = AVURLAsset(url: sourceURL)
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw SingError.undecodableFile("AAC stem compression is unavailable.")
        }
        try await exporter.export(to: outputURL, as: .m4a)
    }
    #else
    private static var canCompressStems: Bool { false }
    #endif


    private static func existingStemURL(in folder: URL, compressedName: String, pcmName: String) -> URL? {
        for name in [compressedName, pcmName] {
            let url = folder.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return nil
    }

    private func folderSize(_ folder: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: [.fileSizeKey]
        ) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += Int64(size)
            }
        }
        return total
    }
}
