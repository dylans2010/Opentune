import Foundation
import OpenTuneCore

// MARK: - DJ voice audio cache
//
// File-based WAV cache under `Caches/OpenTune/DJVoice/`, registered with
// `GlobalCacheManager` as a `FeatureCacheParticipant` (iOS only — the
// manager type does not exist on macOS). LRU eviction with a 250 MB cap
// and 30-day expiration; every entry is a `<cacheKey>.wav` plus a
// `<cacheKey>.json` sidecar carrying the duration/sample rate/voice the
// manager needs to serve a hit without re-synthesizing.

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

    // MARK: - Lookup / store

    /// Cached WAV URL for a key, or `nil` on a miss or an expired entry
    /// (expired entries are removed). Hits refresh the modification date
    /// so eviction stays least-recently-used.
    nonisolated func cachedAudio(forKey key: String) -> URL? {
        let url = fileURL(forKey: key)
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

    /// Full cached audio (file + duration + rate + voice) for a key, or
    /// `nil` when the WAV or its sidecar is missing, expired or unreadable.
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

    /// Copies a rendered WAV into the cache and prunes to the cap.
    /// Returns the cached URL.
    @discardableResult
    nonisolated func storeAudio(_ url: URL, forKey key: String) throws -> URL {
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        let dest = fileURL(forKey: key)
        if FileManager.default.fileExists(atPath: dest.path) {
            try FileManager.default.removeItem(at: dest)
        }
        try FileManager.default.copyItem(at: url, to: dest)
        pruneSync()
        return dest
    }

    /// Stores a rendered WAV plus its metadata sidecar. Returns the
    /// cached URL.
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

    // MARK: - FeatureCacheParticipant

    func cacheMetrics() async -> FeatureCacheMetrics {
        let usage = FeatureCacheDirectory.usage(of: directory)
        return FeatureCacheMetrics(
            id: cacheID, displayName: cacheDisplayName,
            diskBytes: usage.bytes, diskEntries: usage.entries)
    }

    func purgeCacheMemory() async {
        // No in-memory cache; nothing to purge.
    }

    func clearCache() async {
        await clear()
    }

    func pruneCache() async {
        await pruneIfNeeded()
    }

    #if os(iOS)
    /// Registers with the app-wide cache manager. Call once, from
    /// `DJVoiceManager` init, which runs on the main actor.
    @MainActor
    func registerWithGlobalCache() {
        GlobalCacheManager.shared.register(self)
    }
    #endif

    // MARK: - Helpers

    nonisolated private func fileURL(forKey key: String) -> URL {
        directory.appendingPathComponent(key + ".wav")
    }

    nonisolated private func sidecarURL(forKey key: String) -> URL {
        directory.appendingPathComponent(key + ".json")
    }

    nonisolated private func pruneSync() {
        FeatureCacheDirectory.prune(directory, maxBytes: Self.maxBytes, maxAge: Self.maxAge)
    }
}
