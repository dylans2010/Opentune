import Foundation
import OpenTuneCore

/// App-side bridge to the `MusicIntelligenceEngine`. Both "Ask for Music" and
/// playlist generation funnel through this so prompts, artist constraints and
/// refinements share one engine and one session store.
struct MusicIntelligenceService: Sendable {
    let engine: MIEEngine

    init(store: LibraryStore) {
        engine = MIEEngine(environment: MIEEnvironment(store: store))
    }

    func generate(
        _ prompt: String,
        options: MIEGenerateOptions = MIEGenerateOptions(),
        progress: (@Sendable (MIEStage) -> Void)? = nil
    ) async throws -> MIEGenerationResult {
        try await engine.generate(prompt, options: options, progress: progress)
    }

    func refine(
        sessionID: String,
        command: String,
        options: MIEGenerateOptions = MIEGenerateOptions(),
        progress: (@Sendable (MIEStage) -> Void)? = nil
    ) async throws -> MIEGenerationResult {
        try await engine.refine(sessionID: sessionID, command: command, options: options, progress: progress)
    }

    func session(id: String) async -> MIEGenerationSession? {
        await engine.session(id: id)
    }
}
