import Foundation

/// Lightweight diagnostic metadata. Nothing here is persisted as audio; snapshots can be logged or exported as JSON.
public struct AESingDiagnosticsSnapshot: Sendable, Codable, Equatable {
    public var backend: AESingBackendKind
    public var engineState: AESingEngineState
    public var qualityProfile: AESingQualityProfile
    public var modelInitializationMs: Double?
    public var lastActivationLatencyMs: Double?
    public var lastInferenceMs: Double?
    public var averageInferenceMs: Double?
    public var realTimeFactor: Double?
    public var inputBufferUtilization: Double?
    public var outputBufferUtilization: Double?
    public var underruns: Int
    public var residentMemoryMB: Double
    public var thermalState: String
    public var fallbackEvents: [String]
    public var inferenceCount: Int
    public var processedAudioSeconds: Double
    public var persistentSeparatedAudioBytes: Int
    public var fullSongPreprocessingCount: Int
    public var computeUnitBenchmarksMs: [String: Double]
    public var activeSessions: Int
    public var lastError: String?
    public var lastSeekRecoveryMs: Double?
    public var seekRecoveryCount: Int
    public var sliderUpdateCount: Int
}

public final class AESingDiagnostics: @unchecked Sendable {
    private let lock = NSLock()
    private var backend: AESingBackendKind = .listenify
    private var quality: AESingQualityProfile = .automatic
    private var modelInitMs: Double?
    private var lastActivationMs: Double?
    private var lastInferenceMs: Double?
    private var totalInferenceSeconds: Double = 0
    private var inferenceCount: Int = 0
    private var fallbackEvents: [String] = []
    private var processedAudioSeconds: Double = 0
    private var computeBenchmarks: [String: Double] = [:]
    private var activeSessions = 0
    private var lastError: String?
    private var lastSeekRecoveryMs: Double?
    private var seekRecoveryCount: Int = 0
    private var sliderUpdateCount: Int = 0

    public init() {}

    public func setBackend(_ backend: AESingBackendKind) { lock.withLock { self.backend = backend } }
    public func setQuality(_ quality: AESingQualityProfile) { lock.withLock { self.quality = quality } }
    public func recordModelInitialization(seconds: TimeInterval) { lock.withLock { modelInitMs = seconds * 1000 } }
    public func recordActivationLatency(seconds: TimeInterval) { lock.withLock { lastActivationMs = seconds * 1000 } }
    public func recordInference(seconds: TimeInterval) {
        lock.withLock {
            lastInferenceMs = seconds * 1000
            totalInferenceSeconds += seconds
            inferenceCount += 1
        }
    }
    public func recordProcessedAudio(seconds: Double) { lock.withLock { processedAudioSeconds += seconds } }
    public func recordFallback(_ reason: String) { lock.withLock { fallbackEvents.append(reason) } }
    public func recordBenchmark(computeUnits: String, milliseconds: Double) {
        lock.withLock { computeBenchmarks[computeUnits] = milliseconds }
    }
    public func noteSessionStarted() { lock.withLock { activeSessions += 1 } }
    public func noteSessionEnded() { lock.withLock { activeSessions = max(0, activeSessions - 1) } }
    public func recordError(_ message: String?) { lock.withLock { lastError = message } }
    public func recordSeekRecovery(seconds: TimeInterval) {
        lock.withLock {
            lastSeekRecoveryMs = seconds * 1000
            seekRecoveryCount += 1
        }
    }
    public func recordSliderUpdate() { lock.withLock { sliderUpdateCount += 1 } }

    public func reset() {
        lock.withLock {
            modelInitMs = nil; lastActivationMs = nil; lastInferenceMs = nil
            totalInferenceSeconds = 0; inferenceCount = 0; fallbackEvents = []
            processedAudioSeconds = 0; lastError = nil
            lastSeekRecoveryMs = nil; seekRecoveryCount = 0; sliderUpdateCount = 0
        }
    }

    public func snapshot(
        underruns: Int = 0,
        inputUtilization: Double? = nil,
        outputUtilization: Double? = nil,
        thermalState: String = "nominal",
        engineState: AESingEngineState = .inactive
    ) -> AESingDiagnosticsSnapshot {
        let values = lock.withLock {
            (backend, quality, modelInitMs, lastActivationMs, lastInferenceMs, totalInferenceSeconds,
             inferenceCount, fallbackEvents, processedAudioSeconds, computeBenchmarks, activeSessions,
             lastError, lastSeekRecoveryMs, seekRecoveryCount, sliderUpdateCount)
        }
        let averageMs = values.6 > 0 ? values.5 / Double(values.6) * 1000 : nil
        let windowSeconds = Double(AESingModelDescriptor.listenifyNative.hopSamples) / AESingModelDescriptor.listenifyNative.sampleRate
        let rtf: Double? = averageMs.map { ($0 / 1000) / windowSeconds }
        return AESingDiagnosticsSnapshot(
            backend: values.0,
            engineState: engineState,
            qualityProfile: values.1,
            modelInitializationMs: values.2,
            lastActivationLatencyMs: values.3,
            lastInferenceMs: values.4,
            averageInferenceMs: averageMs,
            realTimeFactor: rtf,
            inputBufferUtilization: inputUtilization,
            outputBufferUtilization: outputUtilization,
            underruns: underruns,
            residentMemoryMB: Self.residentMemoryMB(),
            thermalState: thermalState,
            fallbackEvents: values.7,
            inferenceCount: values.6,
            processedAudioSeconds: values.8,
            persistentSeparatedAudioBytes: 0,
            fullSongPreprocessingCount: 0,
            computeUnitBenchmarksMs: values.9,
            activeSessions: values.10,
            lastError: values.11,
            lastSeekRecoveryMs: values.12,
            seekRecoveryCount: values.13,
            sliderUpdateCount: values.14
        )
    }

    private static func residentMemoryMB() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        return Double(info.resident_size) / (1024 * 1024)
    }
}
