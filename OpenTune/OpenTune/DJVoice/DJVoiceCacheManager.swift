import Foundation
import OpenTuneCore

actor DJVoiceCacheManager: FeatureCacheParticipant {
    nonisolated let cacheID = "dj-voice"
    nonisolated let cacheDisplayName = "DJ Voice"

    static let maxBytes: Int64 = 250 * 1024 * 1024
    static let maxAge: TimeInterval = 30 * 24 * 60 * 60

    private struct Sidecar: Codable {
        var duration: TimeInterval
        var sampleRate: Double
        var voiceId: String
        var engineKind: String
        var modelVersion: String
        var cacheKey: String
    }

    nonisolated let directory: URL

    init(directory: URL? = nil) {
        self.directory = directory ?? FeatureCacheDirectory.url("DJVoice")
    }

    nonisolated func cachedAudio(forKey key: String) -> URL? {
        guard let url = existingFileURL(forKey: key) else { return nil }
        guard let values = try? url.resourceValues(
            forKeys: [.contentModificationDateKey, .isRegularFileKey]),
            values.isRegularFile == true else { return nil }
        if let modified = values.contentModificationDate,
           Date().timeIntervalSince(modified) > Self.maxAge {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: sidecarURL(forKey: key))
            return nil
        }
        try? FileManager.default.setAttributes(
            [.modificationDate: Date()], ofItemAtPath: url.path)
        return url
    }

    nonisolated func audio(forKey key: String) -> DJVoiceAudio? {
        guard let url = cachedAudio(forKey: key),
              let data = try? Data(contentsOf: sidecarURL(forKey: key)),
              let sidecar = try? JSONDecoder().decode(Sidecar.self, from: data),
              let engineKind = DJVoiceEngineKind(rawValue: sidecar.engineKind) else {
            return nil
        }
        return DJVoiceAudio(
            fileURL: url, duration: sidecar.duration, sampleRate: sidecar.sampleRate,
            voiceId: sidecar.voiceId, engineKind: engineKind,
            modelVersion: sidecar.modelVersion, cacheKey: sidecar.cacheKey)
    }

    @discardableResult
    nonisolated func storeAudio(_ url: URL, forKey key: String) throws -> URL {
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        for other in Self.audioExtensions {
            try? FileManager.default.removeItem(at: fileURL(forKey: key, ext: other))
        }
        let dest = fileURL(forKey: key, ext: url.pathExtension)
        try FileManager.default.copyItem(at: url, to: dest)
        pruneSync()
        return dest
    }

    @discardableResult
    nonisolated func storeAudio(_ url: URL, audio: DJVoiceAudio, forKey key: String) throws -> URL {
        let dest = try storeAudio(url, forKey: key)
        let sidecar = Sidecar(
            duration: audio.duration, sampleRate: audio.sampleRate,
            voiceId: audio.voiceId, engineKind: audio.engineKind.rawValue,
            modelVersion: audio.modelVersion, cacheKey: key)
        if let data = try? JSONEncoder().encode(sidecar) {
            try? data.write(to: sidecarURL(forKey: key), options: .atomic)
        }
        return dest
    }

    func clear() async {
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
    }

    func storageBytes() async -> Int64 {
        FeatureCacheDirectory.usage(of: directory).bytes
    }

    func pruneIfNeeded() async {
        pruneSync()
    }

    func cacheMetrics() async -> FeatureCacheMetrics {
        let usage = FeatureCacheDirectory.usage(of: directory)
        return FeatureCacheMetrics(
            id: cacheID, displayName: cacheDisplayName,
            diskBytes: usage.bytes, diskEntries: usage.entries)
    }

    func purgeCacheMemory() async {
    }

    func clearCache() async {
        await clear()
    }

    func pruneCache() async {
        await pruneIfNeeded()
    }

    #if os(iOS)
    @MainActor
    func registerWithGlobalCache() {
        GlobalCacheManager.shared.register(self)
    }
    #endif

    private static let audioExtensions = ["wav", "mp3", "m4a", "aac"]

    nonisolated private func fileURL(forKey key: String, ext: String) -> URL {
        let cleaned = ext.lowercased()
        let resolved = Self.audioExtensions.contains(cleaned) ? cleaned : "wav"
        return directory.appendingPathComponent(key + "." + resolved)
    }

    nonisolated private func existingFileURL(forKey key: String) -> URL? {
        for ext in Self.audioExtensions {
            let url = fileURL(forKey: key, ext: ext)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return nil
    }

    nonisolated private func sidecarURL(forKey key: String) -> URL {
        directory.appendingPathComponent(key + ".json")
    }

    nonisolated private func pruneSync() {
        FeatureCacheDirectory.prune(directory, maxBytes: Self.maxBytes, maxAge: Self.maxAge)
    }
}
