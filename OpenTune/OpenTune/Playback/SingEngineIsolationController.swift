import AudioExperienceKit
import Foundation
import OpenTuneCore

/// Serializes backend switching and removes every legacy Sing model asset when
/// the Listenify Engine becomes active. Only legacy Sing model files, compiled
/// artifacts, stem caches and temporary Sing downloads are removed.
@MainActor
final class SingEngineIsolationController {
    static let shared = SingEngineIsolationController()

    struct PurgeReport: Sendable, Equatable {
        var removedItems: Int
        var removedStemCache: Bool
        var remainingLegacyPaths: [String]
        var timestamp: Date
        var isClean: Bool { remainingLegacyPaths.isEmpty }
    }

    private(set) var lastPurgeReport: PurgeReport?
    private(set) var purgeCount = 0

    private init() {}

    /// Must run before any Sing manager can touch legacy model resources.
    func restoreAtLaunch() {
        let backend = SingBackendAuthorization.shared.restoreFromDefaults()
        guard backend == .listenify else { return }
        Task { [weak self] in
            await self?.purgeLegacyAssets()
        }
    }

    /// Revokes legacy authorization first, then cancels and deletes all legacy
    /// assets. Safe to call repeatedly; serialized on the main actor.
    @discardableResult
    func activateListenifyAndPurge() async -> PurgeReport {
        SingBackendAuthorization.shared.setBackend(.listenify)
        return await purgeLegacyAssets()
    }

    @discardableResult
    func purgeLegacyAssets() async -> PurgeReport {
        let gesture = SingBackendAuthorization.shared.currentGeneration
        SingPreparationCoordinator.shared.cancel()
        SingModelManager.shared.cancelAllDownloads()
        VocalSeparationEngine.shared.unloadModels()

        await SingStemCache.shared.removeAll()
        let removedModels = SingModelManager.shared.deleteAllLegacyAssets()
        // A stale asynchronous operation started before the switch must not
        // restore files; check the generation and sweep once more if needed.
        if !SingBackendAuthorization.shared.isGenerationCurrent(gesture) {
            _ = SingModelManager.shared.deleteAllLegacyAssets()
        }
        let remaining = SingModelManager.shared.existingLegacyAssetPaths()
        let report = PurgeReport(
            removedItems: removedModels,
            removedStemCache: true,
            remainingLegacyPaths: remaining,
            timestamp: Date()
        )
        lastPurgeReport = report
        purgeCount += 1
        return report
    }

    func deactivateListenify() {
        SingBackendAuthorization.shared.setBackend(.legacy)
    }
}
