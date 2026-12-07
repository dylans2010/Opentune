import Foundation

import AECodec
import AEDiagnostics
import AEScheduler
import AEIntelligence
import AEOptimization

public extension AudioExperience {

    // MARK: Analysis

    /// Decodes a local file and runs the full MIR pipeline. Never blocks playback.
    @discardableResult
    func analyzeFile(
        at url: URL,
        includeStructure: Bool? = nil,
        includeWaveform: Bool = true,
        includeFingerprint: Bool = false,
        progress: (@Sendable (AEProgressUpdate) -> Void)? = nil
    ) async throws(AEError) -> AEMusicalIntelligence {
        let decoded = try await converter.decode(url)
        return try await intelligence.analyze(
            pcm: decoded.pcm.floats(),
            includeStructure: includeStructure ?? configuration.intelligence.structureAnalysis,
            includeWaveform: includeWaveform,
            includeFingerprint: includeFingerprint,
            progress: progress
        )
    }

    /// Reuses a cached analysis record when the content digest matches.
    func cachedAnalysis(for digest: String) async -> AEMusicalIntelligence? {
        await intelligence.cached(digest: digest)
    }

    // MARK: Optimization

    /// Compiles and verifies an optimization profile for one track.
    ///
    /// The returned profile is only `optimized` when every required verification gate ran and passed.
    func optimize(
        track: AETrackDescriptor,
        intelligence analysis: AEMusicalIntelligence?,
        environment: AEOptimizationEnvironment = .standard,
        progress: (@Sendable (AEProgressUpdate) -> Void)? = nil
    ) async throws(AEError) -> AEOptimizationProfile {
        return try await optimization.optimize(
            track: track,
            intelligence: analysis,
            configuration: configuration,
            environment: environment,
            progress: progress
        )
    }

    /// Queues background optimization. Returns nil when no persistent scheduler is configured.
    func enqueueOptimization(
        for track: AETrackDescriptor,
        intelligence analysis: AEMusicalIntelligence? = nil
    ) async throws -> Int64? {
        guard let scheduler else { return nil }
        return try await scheduler.enqueueOptimization(for: track, intelligence: analysis)
    }

    /// Runs one bounded scheduler pass (launch, download completion, BGProcessingTask).
    func runSchedulerPass(maximumJobs: Int = 8) async -> AEWorkerRunSummary? {
        guard let scheduler else { return nil }
        return await scheduler.start(maximumJobs: maximumJobs)
    }

    func schedulerStatus() async -> AELibraryScheduler.Status? {
        guard let scheduler else { return nil }
        return try? await scheduler.status()
    }

    func pauseOptimization() async {
        await scheduler?.pause()
    }

    func resumeOptimization() async {
        await scheduler?.resume()
    }

    // MARK: Storage & diagnostics

    func storageReport() async -> AEStorageReport? {
        guard let persistence else { return nil }
        return await persistence.storageReport()
    }

    /// Clears disposable analysis caches. Protected originals are never touched.
    @discardableResult
    func clearDisposableAnalysisCache() async throws(AEError) -> Int {
        guard let persistence else { return 0 }
        return try await persistence.clearDisposableAnalysisCache()
    }

    /// Writes a privacy-safe diagnostic bundle (a directory, not a ZIP).
    
    func exportDiagnostics(to directory: URL) async throws(AEError) -> AEDiagnosticBundle {
        return try await diagnostics.export(
            to: directory,
            capabilities: await capabilities(for: nil),
            storage: await storageReport() ?? AEStorageReport()
        )
    }
}
