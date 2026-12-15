import Foundation
import OpenTuneCore
import UIKit

private struct LibraryStoreBox: @unchecked Sendable {
    var store: LibraryStore
}

final class OpenTuneBackupEngine: BackupEngine, @unchecked Sendable {
    private var libraryStore: LibraryStore?
    private weak var library: Library?

    @MainActor
    func configure(library: Library) {
        self.library = library
        self.libraryStore = library.intelligenceStore
    }

    func createBackup(
        settingsJSON: Data,
        libraryJSON: Data,
        includeAudio: Bool,
        onProgress: @escaping @Sendable (BackupProgressEvent) -> Void
    ) async throws -> URL {
        try Task.checkCancellation()
        guard let store = libraryStore else { throw BackupEngineError.libraryUnavailable }
        guard let appSnapshot = try? JSONDecoder().decode(BackupSettingsSnapshot.self, from: settingsJSON) else {
            throw BackupEngineError.invalidBackup(reason: "The settings collected for this backup couldn't be read, so no backup was created.")
        }
        let coreSnapshot = OpenTuneCore.BackupSettingsSnapshot(appSnapshot)
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent(BackupArchiveWriter.fileName())
        let options = BackupExporter.Options(
            includeAudio: includeAudio,
            appVersion: Self.appVersion,
            sourceDevice: await Self.sourceDevice
        )
        let box = LibraryStoreBox(store: store)
        let report = try await runDetached {
            try BackupExporter.export(
                settings: coreSnapshot,
                libraryData: libraryJSON,
                from: box.store,
                to: destination,
                options: options,
                onProgress: { progress in
                    onProgress(BackupProgressEvent(
                        phase: progress.phase == .collecting ? .collecting : .writing,
                        fraction: progress.fraction,
                        currentItem: progress.currentItem
                    ))
                },
                shouldCancel: { Task.isCancelled }
            )
        }
        if !report.skippedLocalTracks.isEmpty || !report.warnings.isEmpty {
            OpenTuneLog.ui.info("Backup export skipped \(report.skippedLocalTracks.count, privacy: .public) local track(s) without audio files; \(report.warnings.count, privacy: .public) warning(s).")
        }
        onProgress(BackupProgressEvent(phase: .done, fraction: 1))
        return report.archiveURL
    }

    func inspectBackup(at url: URL) async throws -> BackupInspection {
        try Task.checkCancellation()
        let validation: BackupValidationReport
        do {
            validation = try BackupManifestValidator.validateArchive(at: url, shouldCancel: { Task.isCancelled })
        } catch {
            throw Self.mapError(error)
        }
        guard validation.isValid, let manifest = validation.manifest else {
            throw BackupEngineError.invalidBackup(reason: Self.invalidReason(from: validation))
        }
        return BackupInspection(
            createdAt: manifest.exportedAt,
            appVersion: manifest.appVersion.isEmpty ? nil : manifest.appVersion,
            includesAudio: manifest.includesAudio,
            playlistCount: manifest.playlists.count,
            trackCount: manifest.playlists.reduce(0) { $0 + $1.songs.count },
            settingsIncluded: !validation.issues.contains { $0.code == "missingSettings" },
            audioFileCount: manifest.audio.count
        )
    }

    func importBackup(
        at url: URL,
        mode: BackupImportMode,
        onProgress: @escaping @Sendable (BackupProgressEvent) -> Void
    ) async throws -> BackupImportReport {
        try Task.checkCancellation()
        guard let store = libraryStore else { throw BackupEngineError.libraryUnavailable }
        onProgress(BackupProgressEvent(phase: .validating, fraction: 0.05))
        let validation: BackupValidationReport
        do {
            validation = try BackupManifestValidator.validateArchive(at: url, shouldCancel: { Task.isCancelled })
        } catch {
            throw Self.mapError(error)
        }
        guard validation.isValid, validation.manifest != nil else {
            throw BackupEngineError.invalidBackup(reason: Self.invalidReason(from: validation))
        }
        try Task.checkCancellation()
        onProgress(BackupProgressEvent(phase: .importing, fraction: 0.3))
        let box = LibraryStoreBox(store: store)
        let outcome = try await runDetached {
            let extractDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("OpenTune-Import-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: extractDir) }
            let extracted = try BackupArchiveReader.extract(from: url, into: extractDir, shouldCancel: { Task.isCancelled })
            let report = BackupImporter.`import`(
                from: extracted,
                into: box.store,
                mode: mode == .merge ? .merge : .replace,
                applySettings: nil,
                shouldCancel: { Task.isCancelled }
            )
            return (report: report, settingsData: Self.settingsData(from: extracted))
        }
        if outcome.report.cancelled { throw CancellationError() }
        if let library {
            await library.refreshAfterImport()
        }
        if !outcome.report.tracksNeedingRedownload.isEmpty {
            OpenTuneLog.ui.info("Backup import finished; \(outcome.report.tracksNeedingRedownload.count, privacy: .public) streamed track(s) need to be downloaded again.")
        }
        return BackupImportReport(
            replacedLibrary: mode == .replace,
            importedPlaylists: outcome.report.playlistsCreated + outcome.report.playlistsMerged,
            importedTracks: outcome.report.songsAdded + outcome.report.localTracksIngested,
            skippedTracks: outcome.report.songsSkippedUnrestorable,
            settingsJSON: outcome.settingsData,
            failedItems: Self.failedItems(from: outcome.report.warnings)
        )
    }

    private static var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
    }

    @MainActor
    private static var sourceDevice: BackupSourceDevice {
        BackupSourceDevice(
            model: UIDevice.current.model,
            osName: UIDevice.current.systemName,
            osVersion: UIDevice.current.systemVersion
        )
    }

    private func runDetached<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        let task = Task.detached(priority: .userInitiated, operation: work)
        do {
            let result = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
            try Task.checkCancellation()
            return result
        } catch {
            throw Self.mapError(error)
        }
    }

    private static func mapError(_ error: Error) -> Error {
        if error is CancellationError { return error }
        if let failure = error as? BackupExporter.Failure, case .cancelled = failure { return CancellationError() }
        if let failure = error as? BackupManifestValidator.Failure, case .cancelled = failure { return CancellationError() }
        if let failure = error as? BackupArchiveReader.Failure, case .cancelled = failure { return CancellationError() }
        return error
    }

    private static func invalidReason(from validation: BackupValidationReport) -> String {
        let reasons = validation.fatals.map(\.message)
        return reasons.isEmpty ? "That file isn't a valid Listenify backup." : reasons.joined(separator: " ")
    }

    private static func settingsData(from extracted: ExtractedBackup) -> Data? {
        if let settingsURL = extracted.settingsURL,
           let data = try? Data(contentsOf: settingsURL),
           let core = BackupManifestValidator.decodeSettings(from: data) {
            return try? JSONEncoder().encode(BackupSettingsSnapshot(core))
        }
        guard let core = extracted.manifest?.settings else { return nil }
        return try? JSONEncoder().encode(BackupSettingsSnapshot(core))
    }

    private static func failedItems(from warnings: [String]) -> [BackupFailedItem] {
        var items: [BackupFailedItem] = []
        var dropped = 0
        for warning in warnings {
            if warning.hasPrefix("No settings applier was provided") { continue }
            if warning.hasPrefix("The source playback session") { continue }
            if items.count >= 20 { dropped += 1; continue }
            items.append(failedItem(from: warning))
        }
        if dropped > 0 {
            items.append(BackupFailedItem(
                name: "And \(dropped) more",
                reason: "More items couldn't be restored."
            ))
        }
        return items
    }

    private static func failedItem(from warning: String) -> BackupFailedItem {
        if let open = warning.firstIndex(of: "“"),
           let close = warning[warning.index(after: open)...].firstIndex(of: "”") {
            let name = String(warning[warning.index(after: open)..<close])
            let rest = warning[warning.index(after: close)...].trimmingCharacters(in: .whitespaces)
            return BackupFailedItem(name: name, reason: rest.isEmpty ? warning : rest)
        }
        return BackupFailedItem(name: "Library", reason: warning)
    }
}

extension OpenTuneCore.BackupSettingsSnapshot {
    init(_ app: BackupSettingsSnapshot) {
        self.init(
            general: General(
                language: app.general?.language,
                region: app.general?.region,
                startupTab: app.general?.startupTab,
                restoreSession: app.general?.restoreSession
            ),
            playback: Playback(
                speed: app.playback?.speed.map(Double.init),
                keepPitch: app.playback?.keepPitch,
                autoplay: app.playback?.autoplay,
                repeatMode: app.playback?.repeatMode.flatMap(RepeatMode.init(rawValue:)),
                shuffleMode: app.playback?.shuffleMode.flatMap(ShuffleMode.init(rawValue:)),
                shuffleIncludeRecommendations: app.playback?.shuffleIncludeRecommendations,
                cellularQuality: app.playback?.cellularQuality,
                wifiOnlyQuality: app.playback?.wifiOnlyQuality,
                defaultSleepMinutes: app.playback?.defaultSleepMinutes,
                sleepFadeSeconds: app.playback?.sleepFadeSeconds.map(Double.init),
                lyricsPreview: app.lyrics?.lyricsPreview,
                animatedBackground: app.appearance?.animatedBackground,
                background: app.playback?.background,
                effectsBypassed: app.playback?.effectsBypassed
            ),
            audioBlobs: AudioBlobs(
                audioEffects: app.playback?.audioEffects,
                transitionProfile: app.playback?.transitionProfile,
                loudness: app.playback?.loudness
            ),
            appearance: Appearance(
                colorScheme: app.appearance?.colorScheme,
                accentPreset: app.appearance?.accentPreset,
                artworkColors: app.appearance?.artworkColors,
                font: app.appearance?.font,
                weight: app.appearance?.weight,
                hapticsEnabled: app.appearance?.hapticsEnabled,
                motionArtwork: app.appearance?.motionArtwork
            ),
            downloads: Downloads(wifiOnly: app.downloads?.wifiOnly),
            sing: Sing(vocalLevel: app.sing?.vocalLevel),
            lyrics: Lyrics(
                fontSize: app.lyrics?.fontSize,
                translateWith: app.lyrics?.translationEngine,
                translationAutomatic: app.lyrics?.translationAutomatic,
                translationMode: app.lyrics?.translationMode,
                translationTargetLanguage: app.lyrics?.translationTargetLanguage,
                translationTargets: app.lyrics?.translationTargets,
                translationEngine: app.lyrics?.translationEngine
            ),
            library: Library(
                layoutGrid: app.library?.layoutGrid,
                tab: app.library?.tab,
                sortField: app.library?.sortField,
                sortAscending: app.library?.sortAscending,
                personalizationEnabled: app.library?.personalizationEnabled
            ),
            haptics: Haptics(
                musicEnabled: app.haptics?.musicEnabled,
                audioReactiveEnabled: app.haptics?.audioReactiveEnabled,
                audioReactiveStreamedSongs: app.haptics?.audioReactiveStreamedSongs,
                audioReactiveStrength: app.haptics?.audioReactiveStrength
            ),
            privacy: Privacy(recordHistory: app.privacy?.recordHistory),
            dj: DJ(
                showExplanations: app.dj?.showExplanations,
                useVoiceModel: app.dj?.useVoiceModel,
                voiceProfiles: app.dj?.voiceProfiles,
                activeVoiceProfileId: app.dj?.activeVoiceProfileId,
                favoriteVoiceIds: app.dj?.favoriteVoiceIds
            ),
            intelligentDownloads: app.intelligentDownloads,
            musicMemoryEnabled: app.musicMemoryEnabled,
            openShareBackgroundSyncEnabled: app.openShareBackgroundSyncEnabled,
            audioProfiles: app.audioProfiles,
            transitions: app.transitions,
            sectionRepeat: app.sectionRepeat
        )
    }
}

extension BackupSettingsSnapshot {
    init(_ core: OpenTuneCore.BackupSettingsSnapshot) {
        self.init(
            general: General(
                language: core.general.language,
                region: core.general.region,
                startupTab: core.general.startupTab,
                restoreSession: core.general.restoreSession
            ),
            appearance: Appearance(
                colorScheme: core.appearance.colorScheme,
                artworkColors: core.appearance.artworkColors,
                animatedBackground: core.playback.animatedBackground,
                hapticsEnabled: core.appearance.hapticsEnabled,
                font: core.appearance.font,
                weight: core.appearance.weight,
                motionArtwork: core.appearance.motionArtwork,
                accentPreset: core.appearance.accentPreset
            ),
            playback: Playback(
                background: core.playback.background,
                defaultSleepMinutes: core.playback.defaultSleepMinutes,
                repeatMode: core.playback.repeatMode?.rawValue,
                shuffleMode: core.playback.shuffleMode?.rawValue,
                speed: core.playback.speed.map(Float.init),
                keepPitch: core.playback.keepPitch,
                autoplay: core.playback.autoplay,
                sleepFadeSeconds: core.playback.sleepFadeSeconds.map(Int.init),
                wifiOnlyQuality: core.playback.wifiOnlyQuality,
                cellularQuality: core.playback.cellularQuality,
                effectsBypassed: core.playback.effectsBypassed,
                shuffleIncludeRecommendations: core.playback.shuffleIncludeRecommendations,
                audioEffects: core.audioBlobs.audioEffects,
                transitionProfile: core.audioBlobs.transitionProfile,
                loudness: core.audioBlobs.loudness
            ),
            lyrics: Lyrics(
                fontSize: core.lyrics.fontSize,
                lyricsPreview: core.playback.lyricsPreview,
                translationAutomatic: core.lyrics.translationAutomatic,
                translationMode: core.lyrics.translationMode,
                translationTargetLanguage: core.lyrics.translationTargetLanguage,
                translationTargets: core.lyrics.translationTargets,
                translationEngine: core.lyrics.translationEngine ?? core.lyrics.translateWith
            ),
            library: Library(
                layoutGrid: core.library.layoutGrid,
                tab: core.library.tab,
                sortField: core.library.sortField,
                sortAscending: core.library.sortAscending,
                personalizationEnabled: core.library.personalizationEnabled
            ),
            downloads: Downloads(wifiOnly: core.downloads.wifiOnly),
            haptics: Haptics(
                musicEnabled: core.haptics.musicEnabled,
                audioReactiveEnabled: core.haptics.audioReactiveEnabled,
                audioReactiveStreamedSongs: core.haptics.audioReactiveStreamedSongs,
                audioReactiveStrength: core.haptics.audioReactiveStrength
            ),
            privacy: Privacy(recordHistory: core.privacy.recordHistory),
            dj: DJ(
                showExplanations: core.dj.showExplanations,
                useVoiceModel: core.dj.useVoiceModel,
                voiceProfiles: core.dj.voiceProfiles,
                activeVoiceProfileId: core.dj.activeVoiceProfileId,
                favoriteVoiceIds: core.dj.favoriteVoiceIds
            ),
            sing: Sing(vocalLevel: core.sing.vocalLevel),
            intelligentDownloads: core.intelligentDownloads,
            musicMemoryEnabled: core.musicMemoryEnabled,
            openShareBackgroundSyncEnabled: core.openShareBackgroundSyncEnabled,
            audioProfiles: core.audioProfiles,
            transitions: core.transitions,
            sectionRepeat: core.sectionRepeat
        )
    }
}
