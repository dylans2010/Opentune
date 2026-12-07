import Foundation
import AEFoundation

/// Host-provided cache for analysis sidecars. The SDK never opens a second store.
public protocol AESidecarCache: Sendable {
    func loadAnalysis(digest: String) async -> AEMusicalIntelligence?
    func storeAnalysis(_ intelligence: AEMusicalIntelligence, digest: String) async
    func removeAnalysis(digest: String) async
}

/// In-memory cache used by the CLI and tests.
public actor AEInMemoryAnalysisCache: AESidecarCache {
    private var storage: [String: AEMusicalIntelligence] = [:]
    public init() {}
    public func loadAnalysis(digest: String) async -> AEMusicalIntelligence? { storage[digest] }
    public func storeAnalysis(_ intelligence: AEMusicalIntelligence, digest: String) async { storage[digest] = intelligence }
    public func removeAnalysis(digest: String) async { storage.removeValue(forKey: digest) }
}

/// Bounded rolling analysis for live radio.
///
/// Only the most recent `maximumSeconds` of audio are retained (fixed memory, no disk growth), and
/// full-track-only products (structure, waveform pyramid, fingerprint) are intentionally absent.
public actor IncrementalAnalysisCoordinator {
    private let maximumSeconds: Double
    private var channels: [[Float]] = []
    private var sampleRate: Double = 0
    private var totalFramesSeen: Int64 = 0
    private var capacityFrames: Int

    public init(maximumSeconds: Double = 30) {
        self.maximumSeconds = max(5, maximumSeconds)
        self.capacityFrames = 0
    }

    public func reset(sampleRate: Double) {
        self.sampleRate = sampleRate
        self.capacityFrames = Int(maximumSeconds * sampleRate)
        channels = []
        totalFramesSeen = 0
    }

    public func ingest(_ pcm: AEFloatPCM) {
        if sampleRate == 0 {
            reset(sampleRate: pcm.format.sampleRate)
        }
        guard pcm.format.sampleRate == sampleRate else { return }
        guard capacityFrames > 0 else { return }
        if channels.isEmpty {
            channels = Array(repeating: [Float](), count: pcm.channels.count)
        }
        guard channels.count == pcm.channels.count else { return }
        totalFramesSeen += Int64(pcm.frameCount)
        for index in 0..<channels.count {
            channels[index].append(contentsOf: pcm.channels[index])
            if channels[index].count > capacityFrames {
                channels[index].removeFirst(channels[index].count - capacityFrames)
            }
        }
    }

    /// Returns a partial analysis of the retained window. Structure and full-track cues are omitted.
    public func analyzeWindow(engine: AEIntelligenceEngine) async throws(AEError) -> AEMusicalIntelligence? {
        guard !channels.isEmpty, let first = channels.first, !first.isEmpty, sampleRate > 0 else { return nil }
        let format = AEAudioFormat(sampleRate: sampleRate, sampleFormat: .float32, channelLayout: .stereo, codec: "LPCM")
        let pcm = AEFloatPCM(format: format, channels: channels)
        var result = try await engine.analyze(pcm: pcm, includeStructure: false, includeWaveform: false, includeFingerprint: false)
        result.contentDigest = ""
        result.durationSeconds = Double(totalFramesSeen) / sampleRate
        result.sections = []
        result.cuePoints = []
        return result
    }
}
