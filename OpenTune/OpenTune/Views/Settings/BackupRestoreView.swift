import OpenShare
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Backup engine seam
//
// ENGINE STATE (2026-12-01, checked against the working tree + progress
// doc): the engine slices HAVE landed under `OpenTuneCore/Sources/OpenTuneCore/Backup/`,
// but they do not yet form one callable API, so the UI keeps this protocol seam.
// Recorded decision (progress doc): writer A's manifest contract wins — format
// `"opentune.backup"`, version/exportedAt/sourceDevice/settings/playlists/audio —
// and writer B drops its duplicate `BackupManifest` and validates against A's
// struct. Push order is A, then B (rebased on A), then C; this slice is committed
// locally only, NOT pushed, per that order.
//
// What still blocks wiring the UI to the engine:
//
// - Duplicate top-level types in OpenTuneCore (the package does not compile
//   as landed): `BackupManifest` is declared twice (BackupManifest.swift:17
//   AND BackupManifestValidator.swift:42, with different shapes and
//   different format identifiers — `"opentune.backup"` vs
//   `"opentune-backup"`), `BackupSettingsSnapshot` twice
//   (BackupSettingsSnapshot.swift:31 AND BackupImporter.swift:204) and
//   `BackupImportedIdentity` twice (BackupManifest.swift:362 AND
//   BackupImporter.swift:9). B's reconciliation must drop all three duplicates.
// - Settings-schema gap: the Core typed `BackupSettingsSnapshot` does
//   not cover this task's allowlist (no general, library, privacy, DJ,
//   lyrics-translation, motion-artwork or file-backed groups) and instead
//   includes the legacy `player.eq*` keys the audit excluded, plus two
//   mistyped fields (`playback.background: Bool` — the real key is the
//   String `"artwork"`; `lyrics.fontSize: Double` — the real key is a String
//   enum raw value). The allowlist in `BackupSettingsCollector` is the
//   authoritative settings schema until that is reconciled — most likely by
//   extending A's snapshot with the missing groups. Do not silently adopt
//   the Core schema (it would drop most backed-up settings).
// - No high-level export facade: `BackupArchiveWriter.write` takes a fully
//   built `BackupManifest` (synchronous, no progress/cancellation); the
//   manifest assembly (playlists, audio entries, source device) is still
//   unowned. The importer (`BackupImporter.import`) needs a `LibraryStore`,
//   which the app reaches as `library.intelligenceStore`.
//
// Once B reconciles, the adapter is one small type: implement `BackupEngine`
// with `BackupArchiveWriter` + `BackupManifestValidator` +
// `BackupArchiveReader` + `BackupImporter`, passing settings through the
// agreed snapshot. No UI changes needed.
//
// Until then `BackupEngineProvider.shared` is `MissingBackupEngine`, which
// fails with a plain-language error instead of pretending to work.
//
// The contract the UI relies on (from the launch progress doc):
// - The ZIP is `OpenTune-Backup-<yyyy-MM-dd-HHmm>.zip` and holds a versioned
//   JSON manifest, `settings.json` (see `BackupSettingsSnapshot`), the
//   library JSON, and — only when the user opts in — audio payload entries.
// - The engine stays Core-pure: it takes encoded JSON in and returns encoded
//   JSON out. The app layer owns the settings allowlist, so the UI encodes
//   the snapshot with `JSONEncoder` and applies the returned settings JSON
//   with `BackupSettingsCollector`.
// - Progress is phased (collecting → writing → sharing on export;
//   validating → importing → done on import) and the running task is
//   cancellable; the engine must honour `Task.checkCancellation()`.
// - Per-file failures are reported, never fatal to unrelated items.

/// One step of a backup job, reported by the engine as it runs.
public struct BackupProgressEvent: Sendable, Equatable {
    public var phase: BackupPhase
    /// Overall progress, 0...1.
    public var fraction: Double
    /// The file or item currently being handled, if any.
    public var currentItem: String?
    public init(phase: BackupPhase, fraction: Double, currentItem: String? = nil) {
        self.phase = phase
        self.fraction = fraction
        self.currentItem = currentItem
    }
}

public enum BackupPhase: Sendable, Equatable {
    case collecting
    case writing
    case sharing
    case validating
    case importing
    case done

    var label: String {
        switch self {
        case .collecting: return "Collecting settings and library"
        case .writing: return "Writing backup file"
        case .sharing: return "Preparing to share"
        case .validating: return "Checking backup file"
        case .importing: return "Importing"
        case .done: return "Done"
        }
    }
}

/// Merge keeps what is already in this library and adds the backup's
/// playlists and songs; Replace deletes the current library first.
/// The choice applies to the library only — settings in the backup always
/// replace the matching settings on this device.
public enum BackupImportMode: String, Sendable, CaseIterable, Identifiable {
    case merge
    case replace
    public var id: String { rawValue }

    var title: String {
        switch self {
        case .merge: return "Merge into existing library"
        case .replace: return "Replace everything"
        }
    }

    var explanation: String {
        switch self {
        case .merge: return "Keeps your current playlists and songs, and adds the ones from the backup. Songs already in your library are not duplicated."
        case .replace: return "Deletes every playlist, liked song and downloaded record on this device first, then restores exactly what is in the backup. This cannot be undone."
        }
    }
}

/// What the engine found inside a backup file, shown before import starts.
public struct BackupInspection: Sendable, Equatable {
    public var createdAt: Date
    public var appVersion: String?
    public var includesAudio: Bool
    public var playlistCount: Int
    public var trackCount: Int
    public var settingsIncluded: Bool
    public var audioFileCount: Int
    public init(
        createdAt: Date, appVersion: String? = nil, includesAudio: Bool = false,
        playlistCount: Int = 0, trackCount: Int = 0, settingsIncluded: Bool = false,
        audioFileCount: Int = 0
    ) {
        self.createdAt = createdAt
        self.appVersion = appVersion
        self.includesAudio = includesAudio
        self.playlistCount = playlistCount
        self.trackCount = trackCount
        self.settingsIncluded = settingsIncluded
        self.audioFileCount = audioFileCount
    }
}

/// One item the import could not restore. Reported, never fatal.
public struct BackupFailedItem: Sendable, Equatable, Identifiable {
    public let id = UUID()
    public var name: String
    public var reason: String
    public init(name: String, reason: String) {
        self.name = name
        self.reason = reason
    }
}

/// The engine's own import result. The view model applies the returned
/// settings JSON through `BackupSettingsCollector` and merges both reports.
public struct BackupImportReport: Sendable, Equatable {
    public var replacedLibrary: Bool
    public var importedPlaylists: Int
    public var importedTracks: Int
    public var skippedTracks: Int
    /// The backup's `settings.json`, if it had one. `nil` means the backup
    /// carried no settings (for example an older backup).
    public var settingsJSON: Data?
    public var failedItems: [BackupFailedItem]
    public init(
        replacedLibrary: Bool = false, importedPlaylists: Int = 0, importedTracks: Int = 0,
        skippedTracks: Int = 0, settingsJSON: Data? = nil, failedItems: [BackupFailedItem] = []
    ) {
        self.replacedLibrary = replacedLibrary
        self.importedPlaylists = importedPlaylists
        self.importedTracks = importedTracks
        self.skippedTracks = skippedTracks
        self.settingsJSON = settingsJSON
        self.failedItems = failedItems
    }
}

public enum BackupEngineError: Error, LocalizedError {
    case engineNotLinked
    case invalidBackup(reason: String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .engineNotLinked:
            return "The backup engine is not available in this build yet. Backups cannot be created or restored right now."
        case .invalidBackup(let reason):
            return reason
        case .cancelled:
            return "Cancelled."
        }
    }
}

/// The backup engine contract (manifest, ZIP, validation, import).
/// Implemented in OpenTuneCore by the engine writers; the UI only talks
/// to this protocol, so the engine can land without UI changes.
public protocol BackupEngine: Sendable {
    /// Builds `OpenTune-Backup-<date>.zip` from the given JSON payloads and
    /// returns the finished file (in the temporary directory). Calls
    /// `onProgress` with phased progress; honours task cancellation.
    func createBackup(
        settingsJSON: Data,
        libraryJSON: Data,
        includeAudio: Bool,
        onProgress: @escaping @Sendable (BackupProgressEvent) -> Void
    ) async throws -> URL
    /// Reads and validates the manifest inside a backup ZIP without
    /// changing anything.
    func inspectBackup(at url: URL) async throws -> BackupInspection
    /// Validates, extracts and applies a backup. Returns the engine's
    /// report plus the backup's `settings.json` for the UI to apply.
    func importBackup(
        at url: URL,
        mode: BackupImportMode,
        onProgress: @escaping @Sendable (BackupProgressEvent) -> Void
    ) async throws -> BackupImportReport
}

/// Swaps in the real engine when it lands. One line, no UI changes.
public enum BackupEngineProvider {
    public static var shared: any BackupEngine = MissingBackupEngine()
}

/// Stand-in until the Core engine lands. Fails loudly instead of faking a backup.
public struct MissingBackupEngine: BackupEngine {
    public init() {}
    public func createBackup(settingsJSON: Data, libraryJSON: Data, includeAudio: Bool, onProgress: @escaping @Sendable (BackupProgressEvent) -> Void) async throws -> URL {
        throw BackupEngineError.engineNotLinked
    }
    public func inspectBackup(at url: URL) async throws -> BackupInspection {
        throw BackupEngineError.engineNotLinked
    }
    public func importBackup(at url: URL, mode: BackupImportMode, onProgress: @escaping @Sendable (BackupProgressEvent) -> Void) async throws -> BackupImportReport {
        throw BackupEngineError.engineNotLinked
    }
}

// MARK: - Estimate

struct BackupEstimate: Equatable {
    /// Settings + library JSON, plus manifest overhead — the metadata-only size.
    var metadataBytes: Int64
    /// Downloaded audio on this device (the payload the toggle adds).
    var audioBytes: Int64
    var playlistCount: Int
    var likedCount: Int
}

// MARK: - View model

@MainActor
final class BackupRestoreViewModel: ObservableObject {
    enum Flow: Equatable {
        case idle
        case exporting
        case exportDone(URL)
        case inspecting
        case readyToImport(URL, BackupInspection)
        case importing
        case importDone(BackupImportReport, BackupSettingsApplyReport?)
        case failed(String)
    }

    @Published private(set) var flow: Flow = .idle
    @Published private(set) var estimate: BackupEstimate?
    @Published private(set) var progress: BackupProgressEvent?
    @Published private(set) var includeAudio = false
    @Published private(set) var importMode: BackupImportMode = .merge
    @Published private(set) var confirmReplace = false

    private var job: Task<Void, Never>?

    /// Non-isolated entry point for the engine's progress callback: hops
    /// back to the main actor before touching published state.
    nonisolated func reportProgress(_ event: BackupProgressEvent) {
        Task { @MainActor [weak self] in self?.progress = event }
    }

    var isBusy: Bool {
        switch flow {
        case .exporting, .inspecting, .importing: return true
        default: return false
        }
    }

    func setIncludeAudio(_ value: Bool) { includeAudio = value }
    func setImportMode(_ mode: BackupImportMode) { importMode = mode }
    func setConfirmReplace(_ value: Bool) { confirmReplace = value }

    func cancel() {
        job?.cancel()
        job = nil
        progress = nil
        flow = .idle
    }

    func reset() {
        job?.cancel()
        job = nil
        progress = nil
        flow = .idle
    }

    /// Computes the size estimate from the real library and settings.
    /// Metadata size is exact (the same bytes that go into the ZIP);
    /// audio size is the downloaded-audio total on this device.
    func refreshEstimate(library: Library, openShareStorage: OpenShareStorage?) async {
        let (snapshot, _) = await BackupSettingsCollector.collect(openShareStorage: openShareStorage)
        let settingsJSON = (try? JSONEncoder().encode(snapshot)) ?? Data()
        let libraryJSON = library.exportBackup()
        estimate = BackupEstimate(
            metadataBytes: Int64(settingsJSON.count + libraryJSON.count + 1024),
            audioBytes: library.downloadedBytes,
            playlistCount: library.playlists.count,
            likedCount: library.liked.count
        )
    }

    func startExport(library: Library, openShareStorage: OpenShareStorage?) {
        guard !isBusy else { return }
        job = Task {
            flow = .exporting
            progress = BackupProgressEvent(phase: .collecting, fraction: 0)
            do {
                let (snapshot, _) = await BackupSettingsCollector.collect(openShareStorage: openShareStorage)
                let settingsJSON = try JSONEncoder().encode(snapshot)
                let libraryJSON = library.exportBackup()
                let url = try await BackupEngineProvider.shared.createBackup(
                    settingsJSON: settingsJSON,
                    libraryJSON: libraryJSON,
                    includeAudio: includeAudio
                ) { [weak self] event in
                    self?.reportProgress(event)
                }
                progress = BackupProgressEvent(phase: .done, fraction: 1)
                flow = .exportDone(url)
                Haptics.notification(.success)
            } catch is CancellationError {
                flow = .idle
                progress = nil
            } catch {
                flow = .failed(error.localizedDescription)
                progress = nil
                Haptics.notification(.error)
            }
        }
    }

    /// Copies the picked file into the temporary directory (so the later
    /// import step does not need the security-scoped URL) and inspects it.
    func pickImport(fileURL: URL) {
        guard !isBusy else { return }
        job = Task {
            flow = .inspecting
            progress = BackupProgressEvent(phase: .validating, fraction: 0)
            do {
                let copyURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("OpenTune-Import-\(UUID().uuidString).zip")
                let didAccess = fileURL.startAccessingSecurityScopedResource()
                defer { if didAccess { fileURL.stopAccessingSecurityScopedResource() } }
                if FileManager.default.fileExists(atPath: copyURL.path) {
                    try FileManager.default.removeItem(at: copyURL)
                }
                try FileManager.default.copyItem(at: fileURL, to: copyURL)
                let inspection = try await BackupEngineProvider.shared.inspectBackup(at: copyURL)
                progress = nil
                flow = .readyToImport(copyURL, inspection)
            } catch is CancellationError {
                flow = .idle
                progress = nil
            } catch {
                flow = .failed(error.localizedDescription)
                progress = nil
            }
        }
    }

    func startImport(
        player: Player,
        haptics: MusicHapticsManager,
        openShareStorage: OpenShareStorage?
    ) {
        guard case .readyToImport(let url, _) = flow, !isBusy else { return }
        let mode = importMode
        job = Task {
            flow = .importing
            progress = BackupProgressEvent(phase: .validating, fraction: 0)
            do {
                let report = try await BackupEngineProvider.shared.importBackup(at: url, mode: mode) { [weak self] event in
                    self?.reportProgress(event)
                }
                var settingsReport: BackupSettingsApplyReport?
                if let settingsJSON = report.settingsJSON {
                    if let snapshot = try? JSONDecoder().decode(BackupSettingsSnapshot.self, from: settingsJSON) {
                        settingsReport = await BackupSettingsCollector.apply(
                            snapshot, player: player, haptics: haptics, openShareStorage: openShareStorage
                        )
                    } else {
                        settingsReport = BackupSettingsApplyReport(skipped: [
                            BackupSettingsSkippedKey(key: "settings.json", reason: "The backup's settings could not be read; your current settings were kept.")
                        ])
                    }
                }
                progress = BackupProgressEvent(phase: .done, fraction: 1)
                flow = .importDone(report, settingsReport)
                Haptics.notification(.success)
            } catch is CancellationError {
                flow = .idle
                progress = nil
            } catch {
                flow = .failed(error.localizedDescription)
                progress = nil
                Haptics.notification(.error)
            }
        }
    }
}

// MARK: - View

struct BackupRestoreView: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var haptics: MusicHapticsManager
    @EnvironmentObject private var openShare: OpenShareCenter
    @StateObject private var model = BackupRestoreViewModel()

    @State private var showImporter = false
    @State private var showExporter = false
    @State private var exportDocument = BackupZipFileDocument(data: Data())

    var body: some View {
        List {
            exportSection
            importSection
            whatsIncludedSection
        }
        .navigationTitle("Backup & Restore")
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.refreshEstimate(library: library, openShareStorage: openShare.configuration.storage) }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.zip],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                model.pickImport(fileURL: url)
            }
        }
        .fileExporter(
            isPresented: $showExporter,
            document: exportDocument,
            contentType: .zip,
            defaultFilename: backupFilename
        ) { result in
            if case .success = result { Haptics.notification(.success) }
        }
        .alert("Couldn't finish", isPresented: Binding(
            get: { if case .failed = model.flow { return true } else { return false } },
            set: { if !$0 { model.reset() } }
        )) {
            Button("OK", role: .cancel) { model.reset() }
        } message: {
            if case .failed(let message) = model.flow {
                Text(message)
            }
        }
        .confirmationDialog(
            "Replace your entire library?",
            isPresented: Binding(
                get: { model.confirmReplace },
                set: { model.setConfirmReplace($0) }
            ),
            titleVisibility: .visible
        ) {
            Button("Replace Everything", role: .destructive) {
                model.setConfirmReplace(false)
                model.startImport(player: player, haptics: haptics, openShareStorage: openShare.configuration.storage)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This deletes every playlist, liked song and downloaded record on this device, then restores exactly what is in the backup. This cannot be undone.")
        }
    }

    // MARK: Export

    private var exportSection: some View {
        Section {
            if case .exporting = model.flow {
                progressRow
            } else if case .exportDone(let url) = model.flow {
                exportDoneRow(url: url)
            } else {
                Toggle("Include audio files", isOn: Binding(
                    get: { model.includeAudio },
                    set: { model.setIncludeAudio($0) }
                ))
                .frame(minHeight: 44)
                if let estimate = model.estimate {
                    Text(estimateText(estimate))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Button {
                    model.startExport(library: library, openShareStorage: openShare.configuration.storage)
                } label: {
                    Label("Create Backup", systemImage: "externaldrive.badge.plus")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .disabled(model.isBusy)
                .accessibilityLabel("Create backup")
            }
        } header: {
            Text("Back Up")
        } footer: {
            Text("A backup holds your settings and your library (playlists and liked songs). Audio files are included only if you turn that on — they can be large, so metadata-only is the default.")
        }
    }

    private func estimateText(_ estimate: BackupEstimate) -> String {
        let metadata = ByteCountFormatter.string(fromByteCount: estimate.metadataBytes, countStyle: .file)
        if model.includeAudio {
            let audio = ByteCountFormatter.string(fromByteCount: estimate.audioBytes, countStyle: .file)
            let total = ByteCountFormatter.string(fromByteCount: estimate.metadataBytes + estimate.audioBytes, countStyle: .file)
            return "About \(total) in total — \(metadata) of settings and library, plus \(audio) of downloaded audio. \(estimate.playlistCount) playlists • \(estimate.likedCount) liked songs."
        } else {
            return "About \(metadata) — settings and library only. No audio files. \(estimate.playlistCount) playlists • \(estimate.likedCount) liked songs."
        }
    }

    private var progressRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let progress = model.progress {
                Text(progress.phase.label)
                    .font(.subheadline)
                ProgressView(value: progress.fraction)
                    .progressViewStyle(.linear)
                if let item = progress.currentItem {
                    Text(item)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } else {
                ProgressView()
            }
            Button(role: .cancel) {
                model.cancel()
            } label: {
                Text("Cancel")
                    .frame(minHeight: 44)
            }
            .accessibilityLabel("Cancel backup")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func exportDoneRow(url: URL) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Backup ready", systemImage: "checkmark.circle.fill")
                .font(.headline)
                .foregroundStyle(.green)
            Text(url.lastPathComponent)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            ShareLink(item: url) {
                Label("Share Backup", systemImage: "square.and.arrow.up")
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            Button {
                exportDocument = BackupZipFileDocument(data: (try? Data(contentsOf: url)) ?? Data())
                showExporter = true
            } label: {
                Label("Save to Files…", systemImage: "folder")
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .accessibilityLabel("Save backup to Files")
            Button {
                model.reset()
            } label: {
                Text("Make Another Backup")
                    .frame(minHeight: 44)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Import

    private var importSection: some View {
        Section {
            switch model.flow {
            case .inspecting, .importing:
                progressRow
            case .readyToImport(_, let inspection):
                inspectionRow(inspection: inspection)
            case .importDone(let report, let settingsReport):
                importDoneRow(report: report, settingsReport: settingsReport)
            default:
                Button {
                    showImporter = true
                } label: {
                    Label("Choose a Backup File…", systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .disabled(model.isBusy)
                .accessibilityLabel("Choose a backup file to restore")
            }
        } header: {
            Text("Restore")
        } footer: {
            Text("Backups are ZIP files created by OpenTune. The file is checked before anything is imported, and a bad file is rejected without changing your library.")
        }
    }

    private func inspectionRow(inspection: BackupInspection) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Backup from \(inspection.createdAt, format: .dateTime.date().time())")
                    .font(.headline)
                if let version = inspection.appVersion {
                    Text("Created by OpenTune \(version)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Text("\(inspection.playlistCount) playlists • \(inspection.trackCount) tracks")
                    .font(.subheadline)
                Text(inspection.settingsIncluded ? "Includes settings" : "No settings in this backup")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(inspection.includesAudio ? "Includes \(inspection.audioFileCount) audio files" : "No audio files — streamed songs will play from the catalogue; local-only tracks need their audio files to play.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Picker("How to import", selection: Binding(
                get: { model.importMode },
                set: { model.setImportMode($0) }
            )) {
                ForEach(BackupImportMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityLabel("How to import the backup")

            Text(model.importMode.explanation)
                .font(.subheadline)
                .foregroundStyle(.secondary)

            Text("Settings in the backup always replace the matching settings on this device, whichever option you pick.")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            Button {
                if model.importMode == .replace {
                    model.setConfirmReplace(true)
                } else {
                    model.startImport(player: player, haptics: haptics, openShareStorage: openShare.configuration.storage)
                }
            } label: {
                Label("Import Backup", systemImage: "arrow.down.circle")
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .accessibilityLabel("Import backup")

            Button(role: .cancel) {
                model.reset()
            } label: {
                Text("Choose a Different File")
                    .frame(minHeight: 44)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func importDoneRow(report: BackupImportReport, settingsReport: BackupSettingsApplyReport?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(report.replacedLibrary ? "Library replaced" : "Import finished", systemImage: "checkmark.circle.fill")
                .font(.headline)
                .foregroundStyle(.green)
            Text("\(report.importedPlaylists) playlists • \(report.importedTracks) tracks restored")
                .font(.subheadline)
            if report.skippedTracks > 0 {
                Text("\(report.skippedTracks) tracks could not be restored.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if let settingsReport {
                if settingsReport.appliedCount > 0 {
                    Text("\(settingsReport.appliedCount) settings applied.")
                        .font(.subheadline)
                }
                if !settingsReport.skipped.isEmpty {
                    Text("\(settingsReport.skipped.count) settings were skipped and your current values were kept.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                ForEach(settingsReport.restartNotes, id: \.self) { note in
                    Text(note)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            if !report.failedItems.isEmpty {
                Text("Could not restore:")
                    .font(.headline)
                ForEach(report.failedItems) { item in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                            .font(.subheadline)
                        Text(item.reason)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if let settingsReport, !settingsReport.skipped.isEmpty {
                Text("Skipped settings:")
                    .font(.headline)
                ForEach(settingsReport.skipped) { skipped in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(skipped.key)
                            .font(.subheadline)
                        Text(skipped.reason)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Button {
                model.reset()
            } label: {
                Text("Done")
                    .frame(minHeight: 44)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: What's included

    private var whatsIncludedSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                includedLine("Settings — appearance, playback, lyrics, library, downloads, haptics, privacy, DJ and Sing preferences, plus your audio profiles, transition presets and repeat sections.")
                includedLine("Library — your playlists and liked songs.")
                includedLine("Audio files — only if you turn “Include audio files” on. Local-only tracks can only be restored if their audio files are in the backup.")
                includedLine("Never included — passwords, sign-in details or any other credentials. OpenTune does not store any, and a backup never contains them.")
                includedLine("Not included — listening history, statistics, downloaded-track records, or Open Share sync links.")
            }
            .font(.subheadline)
            .frame(maxWidth: .infinity, alignment: .leading)
        } header: {
            Text("What's in a Backup")
        }
    }

    private func includedLine(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "checkmark")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(text)
        }
    }

    private var backupFilename: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd-HHmm"
        return "OpenTune-Backup-\(formatter.string(from: Date())).zip"
    }
}

// MARK: - FileDocument for saving a finished ZIP

struct BackupZipFileDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.zip] }
    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
