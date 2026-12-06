#if canImport(SwiftUI)
import Observation
import SwiftUI

/// Real synchronization state for the Cloud Sync screen.
@Observable
@MainActor
public final class CloudSyncModel {
    public private(set) var diagnostics: CloudDiagnosticsSnapshot?
    public private(set) var isSyncing = false
    public private(set) var errorMessage: String?
    public private(set) var lastSyncFinishedAt: Date?
    public private(set) var restorationProgress: RestorationProgress?
    public private(set) var restorationMessage: String?
    public private(set) var isRestoring = false

    /// Runs before every sync to capture subsystem changes (for example
    /// playlists) into the outbox. Failures stop the sync rather than silently
    /// syncing a partial snapshot.
    public var prepareForSync: (@Sendable () async throws -> Void)?

    private let engine: CloudSyncEngine
    private let diagnosticsProvider: SynchronizationDiagnostics
    private let settingsSync: SettingsSyncService
    private let manageDevicesModel: ManageDevicesModel
    private let restorationCoordinator: AccountRestorationCoordinator?

    public init(
        engine: CloudSyncEngine,
        diagnosticsProvider: SynchronizationDiagnostics,
        settingsSync: SettingsSyncService,
        manageDevicesModel: ManageDevicesModel,
        restorationCoordinator: AccountRestorationCoordinator? = nil
    ) {
        self.engine = engine
        self.diagnosticsProvider = diagnosticsProvider
        self.settingsSync = settingsSync
        self.manageDevicesModel = manageDevicesModel
        self.restorationCoordinator = restorationCoordinator
    }

    public var devicesModel: ManageDevicesModel { manageDevicesModel }

    public var registeredDeviceCount: Int {
        manageDevicesModel.devices.count
    }

    public func refresh() async {
        diagnostics = await diagnosticsProvider.snapshot()
    }

    public func syncNow() async {
        guard !isSyncing else { return }
        isSyncing = true
        errorMessage = nil
        defer { isSyncing = false }
        do {
            try await prepareForSync?()
            _ = try await settingsSync.captureLocalChanges()
            try await settingsSync.flush()
            let report = try await engine.syncNow()
            lastSyncFinishedAt = report.finishedAt
        } catch let error as CloudError {
            errorMessage = error.localizedDescription
        } catch {
            errorMessage = "Synchronization stopped unexpectedly."
        }
        await manageDevicesModel.load()
        await refresh()
    }

    /// Re-reads account data through the resumable restoration coordinator.
    /// Only stages that actually completed are reported as complete.
    public func restoreFromCloud() async {
        guard let restorationCoordinator, !isRestoring else { return }
        isRestoring = true
        restorationMessage = nil
        defer { isRestoring = false }
        let result = await restorationCoordinator.restore()
        restorationProgress = result.progress
        switch result.outcome {
        case .completed:
            restorationMessage = "Account data restored."
        case .partiallyCompleted:
            restorationMessage = "Essential data restored; history continues in the background."
        case .failed:
            restorationMessage = result.errorMessage ?? "Restoration stopped before finishing."
        case .cancelled:
            restorationMessage = "Restoration was cancelled."
        }
        await refresh()
    }
}

/// Native Cloud Sync destination shared by iOS and macOS.
public struct CloudSyncSettingsView: View {
    @State private var model: CloudSyncModel
    @State private var confirmRestore = false

    public init(model: CloudSyncModel) {
        _model = State(initialValue: model)
    }

    public var body: some View {
        List {
            Section {
                LabeledContent("Status", value: statusText)
                LabeledContent("Last successful sync", value: lastSyncText)
                LabeledContent("Registered devices", value: "\(model.registeredDeviceCount)")
                LabeledContent("Pending changes", value: "\(model.diagnostics?.pendingOperations ?? 0)")
                if let revision = model.diagnostics?.serverRevision {
                    LabeledContent("Cloud revision", value: revision.description)
                }
                Button {
                    Task { await model.syncNow() }
                } label: {
                    HStack {
                        Label("Sync Now", systemImage: "arrow.triangle.2.circlepath")
                        if model.isSyncing {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(model.isSyncing)
            } header: {
                Text("Account Synchronization")
            } footer: {
                Text("Playlists, settings and music intelligence follow your OpenTunes account to every signed-in device.")
            }

            Section("Your Data") {
                NavigationLink {
                    ManageDevicesView(model: model.devicesModel)
                } label: {
                    Label("Manage Devices", systemImage: "laptopcomputer.and.iphone")
                }
                NavigationLink {
                    CloudDiagnosticsView(model: model)
                } label: {
                    Label("Synchronization Details", systemImage: "waveform.path.ecg")
                }
            }

            if let error = model.errorMessage {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
            }

            Section {
                Button {
                    confirmRestore = true
                } label: {
                    HStack {
                        Label("Restore from Cloud…", systemImage: "icloud.and.arrow.down")
                        if model.isRestoring { Spacer(); ProgressView() }
                    }
                }
                .disabled(model.isRestoring)
                if let progress = model.restorationProgress {
                    LabeledContent("Restored stages", value: "\(progress.completedStages.count) of \(progress.totalStages)")
                }
                if let message = model.restorationMessage {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                }
            } footer: {
                Text("Restoration re-reads your account data stage by stage and never deletes changes that have not synced.")
            }
        }
        .navigationTitle("Cloud Sync")
        .refreshable { await model.refresh() }
        .task {
            await model.devicesModel.load()
            await model.refresh()
        }
        .confirmationDialog("Restore account data from the cloud?", isPresented: $confirmRestore, titleVisibility: .visible) {
            Button("Restore") {
                Task { await model.restoreFromCloud() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Existing unsynced changes are kept and merged; nothing is deleted.")
        }
    }

    private var statusText: String {
        switch model.diagnostics?.syncStatus {
        case "syncing": return "Syncing…"
        case "offline": return "Offline — changes saved"
        case "failed": return "Needs attention"
        default: return "Up to date"
        }
    }

    private var lastSyncText: String {
        guard let date = model.lastSyncFinishedAt ?? model.diagnostics?.lastSyncAt else {
            return "Not yet synced"
        }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}

/// Raw, honest synchronization diagnostics.
public struct CloudDiagnosticsView: View {
    public let model: CloudSyncModel

    public init(model: CloudSyncModel) {
        self.model = model
    }

    public var body: some View {
        List {
            if let diag = model.diagnostics {
                Section("Synchronization") {
                    LabeledContent("Status", value: diag.syncStatus)
                    LabeledContent("Pending operations", value: "\(diag.pendingOperations)")
                    LabeledContent("Server revision", value: diag.serverRevision.description)
                    LabeledContent("Cursor", value: diag.cursor ?? "—")
                    LabeledContent("Tombstones", value: "\(diag.tombstoneCount)")
                }
                Section("Last Sync") {
                    LabeledContent("Finished", value: diag.lastSyncAt?.formatted(date: .abbreviated, time: .shortened) ?? "—")
                    LabeledContent("Duration", value: diag.lastSyncDuration.map { String(format: "%.2f s", $0) } ?? "—")
                    LabeledContent("Pushed", value: "\(diag.lastSyncPushed)")
                    LabeledContent("Pulled", value: "\(diag.lastSyncPulled)")
                    LabeledContent("Suppressed", value: "\(diag.lastSyncSuppressed)")
                }
                Section("Intelligence Snapshots") {
                    if diag.acceptedSnapshotRevisions.isEmpty {
                        Text("No snapshots accepted on this device yet.").foregroundStyle(.secondary)
                    } else {
                        ForEach(diag.acceptedSnapshotRevisions.keys.sorted(), id: \.self) { key in
                            LabeledContent(key, value: "revision \(diag.acceptedSnapshotRevisions[key] ?? 0)")
                        }
                    }
                }
                if let error = diag.lastError {
                    Section("Last Error") {
                        Text(error).foregroundStyle(.red)
                    }
                }
            } else {
                Text("Reading synchronization state…").foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Synchronization Details")
        .task { await model.refresh() }
    }
}
#endif
