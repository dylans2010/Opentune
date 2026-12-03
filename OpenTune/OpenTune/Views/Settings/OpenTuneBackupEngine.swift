import Foundation
import OpenTuneCore
import UIKit

// MARK: - Backup engine adapter
//
// The real `BackupEngine` over the Core engine slices: export via
// `BackupExporter`, inspection via `BackupManifestValidator`, import via
// `BackupManifestValidator` + `BackupArchiveReader` + `BackupImporter`.
// This is the default engine used by the UI (`BackupEngineProvider.shared`).
//
// Two types named `BackupSettingsSnapshot` exist on purpose and are NOT
// renamed (renaming would churn both slices):
// - the app's (`BackupSettingsCollector.swift`) — the allowlist shape the UI
//   collects and applies, with `String` enum raw values;
// - Core's (`OpenTuneCore.BackupSettingsSnapshot`) — the engine shape the
//   manifest carries, now covering the same allowlist (wiring slice).
// The adapter converts between them at the boundary: app → Core on export
// (the UI hands the engine encoded app JSON), Core → app on import (the UI
// applies the returned settings JSON through `BackupSettingsCollector`).
// Every conversion is field-by-field below; groups with no counterpart are
// dropped and noted (Core `audioAnalysis` and the `gapless`/`monoAudio`/
// `stereoBalance` playback fields have no app-side field; Core
// `playback.animatedBackground`/`playback.lyricsPreview` are the same
// underlying keys the app keeps under appearance/lyrics).
//
// Threading: the engine pieces are synchronous, so export and import run
// in a detached task (`runDetached`) — the UI never blocks on a ZIP write
// and the running job stays cancellable between phases. The store is handed
// across that boundary in `LibraryStoreBox`; `LibraryStore` serializes all
// state access on its own queue, so one detached job at a time is safe
// (the UI also guards with `isBusy`). Settings are NOT applied here: the
// importer runs with no settings applier and the adapter returns the
// converted settings JSON for the view model to apply, exactly as the
// `BackupEngine` contract promises.

/// Hands a `LibraryStore` across the detached-task boundary. See above.
private struct LibraryStoreBox: @unchecked Sendable {
    var store: LibraryStore
}

final class OpenTuneBackupEngine: BackupEngine, @unchecked Sendable {

    /// Set once from the main actor before any export/import (the view model
    /// configures it from the live `Library`); never mutated afterwards.
    private var libraryStore: LibraryStore?
    private weak var library: Library?

    @MainActor
    func configure(library: Library) {
        self.library = library
        self.libraryStore = library.intelligenceStore
    }

    // MARK: - Export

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
        // Device info is read here, on the calling task — not inside the
        // detached task below.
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

    // MARK: - Inspection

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
            // The validator warns `missingSettings` when settings.json is
            // absent (the settings also live inside the manifest).
            settingsIncluded: !validation.issues.contains { $0.code == "missingSettings" },
            audioFileCount: manifest.audio.count
        )
    }

    // MARK: - Import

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
            // Caller-owned temp dir, deleted afterwards whatever happens.
            let extractDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("OpenTune-Import-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: extractDir) }
            let extracted = try BackupArchiveReader.extract(from: url, into: extractDir, shouldCancel: { Task.isCancelled })
            // No settings applier: the importer would report settings as
            // skipped, but the adapter returns the settings JSON for the
            // view model to apply through `BackupSettingsCollector` instead.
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
        // One refresh for the whole import: the importer writes per item
        // through store primitives, so the library mirrors are rebuilt once
        // here instead of once per item.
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

    // MARK: - Helpers

    private static var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
    }

    @MainActor
    private static var sourceDevice: BackupSourceDevice {
        // Model and OS only — never identifiers (no device name, serial,
        // UDID, account or advertising id).
        BackupSourceDevice(
            model: UIDevice.current.model,
            osName: UIDevice.current.systemName,
            osVersion: UIDevice.current.systemVersion
        )
    }

    /// Runs synchronous engine work on a background thread, cancelling the
    /// detached task when the caller is cancelled. The engine's own
    /// `shouldCancel` closures read the detached task's flag, so a cancel
    /// between phases stops the work; a cancel during the synchronous ZIP
    /// write only takes effect once the write returns (the writer has no
    /// mid-write hook) — the finished file is then dropped by the caller.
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

    /// The engine's cancellation failures become `CancellationError` so the
    /// view model takes its cancelled path; everything else passes through.
    private static func mapError(_ error: Error) -> Error {
        if error is CancellationError { return error }
        if let failure = error as? BackupExporter.Failure, case .cancelled = failure { return CancellationError() }
        if let failure = error as? BackupManifestValidator.Failure, case .cancelled = failure { return CancellationError() }
        if let failure = error as? BackupArchiveReader.Failure, case .cancelled = failure { return CancellationError() }
        return error
    }

    private static func invalidReason(from validation: BackupValidationReport) -> String {
        let reasons = validation.fatals.map(\.message)
        return reasons.isEmpty ? "That file isn't a valid OpenTune backup." : reasons.joined(separator: " ")
    }

    /// The backup's settings as the app's snapshot JSON, for the view model
    /// to apply. Prefers the standalone `settings.json`; falls back to the
    /// copy embedded in the manifest (the importer's rule).
    private static func settingsData(from extracted: ExtractedBackup) -> Data? {
        if let settingsURL = extracted.settingsURL,
           let data = try? Data(contentsOf: settingsURL),
           let core = BackupManifestValidator.decodeSettings(from: data) {
            return try? JSONEncoder().encode(BackupSettingsSnapshot(core))
        }
        guard let core = extracted.manifest?.settings else { return nil }
        return try? JSONEncoder().encode(BackupSettingsSnapshot(core))
    }

    /// Turns importer warnings into per-item failures for the UI. Two
    /// warnings are not failures and are dropped: the settings-applier note
    /// (the adapter returns the settings JSON for the view model to apply
    /// instead) and the Merge playback-session note (by design — Merge never
    /// restores the source session). Capped so one bad backup can't flood
    /// the summary.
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

// MARK: - Snapshot conversion (app <-> Core)
//
// The app snapshot is the allowlist shape; the Core snapshot is the engine
// shape. Both now cover the same allowlist — these inits are mechanical
// field mappings, plus the two cross-group keys (`player.animatedBackground`
// and `player.lyricsPreview`, which the app keeps under appearance/lyrics
// and Core keeps under playback).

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
