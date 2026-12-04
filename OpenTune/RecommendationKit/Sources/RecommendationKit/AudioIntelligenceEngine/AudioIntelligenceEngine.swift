import Foundation
import RecommendationNative

/// Acoustic analysis for authorized audio only. It never blocks playback,
/// never downloads audio, and never sees a track it was not given samples
/// for. Results are cached by track identity plus an audio version key,
/// so a re-decoded file is analysed again instead of reusing stale data.
public actor AudioIntelligenceEngine {
    private struct Entry {
        var trackID: String
        var features: RKAudioFeatures
        var analyzedAt: Date
        var version: String
    }

    private var cache: [String: Entry] = [:]
    private var failures: [String: Date] = [:]
    private var inFlight: [String: Task<RKAudioFeatures?, Never>] = [:]
    private let capacity: Int

    public init(capacity: Int = 2_000) {
        self.capacity = max(50, capacity)
    }

    /// Analyses `samples` (mono PCM in [-1, 1]) off the main actor. A
    /// repeated request for the same key and version joins the in-flight
    /// analysis instead of starting a second one.
    public func features(
        for trackID: String,
        version: String,
        samples: [Float],
        sampleRate: Double
    ) async -> RKAudioFeatures? {
        let key = "\(trackID)#\(version)#\(sampleRate)"
        if let entry = cache[key] { return entry.features }
        // A failed analysis is remembered for this decode version, so the
        // same unusable buffer is not re-analysed on every request.
        if failures[key] != nil { return nil }
        if let task = inFlight[key] { return await task.value }
        guard !samples.isEmpty, sampleRate > 0 else { return nil }
        let task = Task.detached(priority: .utility) {
            Self.analyse(samples: samples, sampleRate: sampleRate)
        }
        inFlight[key] = task
        let result = await task.value
        inFlight.removeValue(forKey: key)
        if let result {
            failures.removeValue(forKey: key)
            store(result, trackID: trackID, key: key, version: version)
        } else {
            storeFailure(key: key)
        }
        return result
    }

    public func cachedFeatures(for trackID: String, version: String) -> RKAudioFeatures? {
        // Entries are keyed "trackID#version#sampleRate"; an exact key
        // without the rate could never match, silently turning every
        // cache read into a miss.
        cache.values
            .filter { $0.trackID == trackID && $0.version == version }
            .max { $0.analyzedAt < $1.analyzedAt }?
            .features
    }

    /// The cached analysis for a track under any decode version, newest
    /// first. Used by request-time paths that only read; analysis itself
    /// is scheduled off the request path.
    public func anyCachedFeatures(for trackID: String) -> RKAudioFeatures? {
        cache.values
            .filter { $0.trackID == trackID }
            .max { $0.analyzedAt < $1.analyzedAt }?
            .features
    }

    /// Extracts a stable subset of the samples to bound analysis cost:
    /// acoustic character is measured on up to `maximumSeconds` taken
    /// from the beginning and middle of the track.
    public nonisolated static func analyse(
        samples: [Float],
        sampleRate: Double,
        maximumSeconds: Double = 90
    ) -> RKAudioFeatures? {
        guard sampleRate.isFinite, sampleRate > 0, !samples.isEmpty else { return nil }
        let maximum = max(1, Int(maximumSeconds * sampleRate))
        var window = samples
        if samples.count > maximum {
            let half = maximum / 2
            let middleStart = max(0, (samples.count - half) / 2)
            window = Array(samples.prefix(half)) + Array(samples[middleStart..<(middleStart + half)])
        }
        var output = RKAudioFeatures()
        let status = window.withUnsafeBufferPointer { buffer in
            rk_analyse_audio(buffer.baseAddress, buffer.count, sampleRate, &output)
        }
        guard status == RK_OK, output.analyzed_frames > 0 else { return nil }
        return output
    }

    public private(set) var analyzedCount: Int = 0

    public func clear() {
        cache.removeAll()
        failures.removeAll()
        inFlight.removeAll()
    }

    private func storeFailure(key: String) {
        failures[key] = Date()
        if failures.count > capacity {
            let oldest = failures.sorted { $0.value < $1.value }
                .prefix(failures.count - capacity)
                .map(\.key)
            for key in oldest { failures.removeValue(forKey: key) }
        }
    }

    private func store(
        _ features: RKAudioFeatures,
        trackID: String,
        key: String,
        version: String
    ) {
        analyzedCount += 1
        cache[key] = Entry(
            trackID: trackID, features: features, analyzedAt: Date(), version: version
        )
        if cache.count > capacity {
            let oldest = cache.sorted { $0.value.analyzedAt < $1.value.analyzedAt }
                .prefix(cache.count - capacity)
                .map(\.key)
            for key in oldest { cache.removeValue(forKey: key) }
        }
    }
}
