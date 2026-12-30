import SwiftUI

/// Apple Watch management inside Listenify Connect. Shows real WatchSyncEngine
/// values and actions for synchronization, media, artwork and diagnostics.
struct LCWDeviceManagementView: View {
    let accountID: String?

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: Library
    @State private var engine = WSEEngineCoordinator.shared
    @State private var showPairing = false
    @State private var showDownloads = false
    @State private var showArtwork = false
    @State private var showDiagnostics = false
    @State private var confirmRebuild = false
    @State private var confirmUnpair = false
    @State private var showWLREStorage = false

    var body: some View {
        List {
            if engine.isPaired {
                deviceSection
                syncSection
                WLREDownloadsSection(showStorage: $showWLREStorage)
                actionsSection
                storageSection
                unpairSection
            } else {
                Section {
                    ContentUnavailableView(
                        "No Apple Watch Set Up",
                        systemImage: "applewatch",
                        description: Text("Pair an Apple Watch from Listenify Connect to manage it here.")
                    )
                    Button("Pair Apple Watch") { showPairing = true }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .navigationTitle("Manage Apple Watch")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
        .task {
            engine.setAccountID(accountID)
            engine.start(library: library)
            engine.refreshHealthReport()
            WLRECoordinator.shared.start(library: library)
        }
        .fullScreenCover(isPresented: $showPairing) {
            LCWPairingSetupView(accountID: accountID)
                .environmentObject(library)
        }
        .sheet(isPresented: $showDownloads) {
            NavigationStack { WSEDownloadedMusicView() }
                .environmentObject(library)
        }
        .sheet(isPresented: $showArtwork) {
            NavigationStack { WSEArtworkCacheView() }
        }
        .sheet(isPresented: $showDiagnostics) {
            NavigationStack { WSEWatchDiagnosticsView() }
        }
        .sheet(isPresented: $showWLREStorage) {
            NavigationStack { WLREStorageManagementView() }
        }
        .confirmationDialog("Rebuild Watch Library?", isPresented: $confirmRebuild, titleVisibility: .visible) {
            Button("Rebuild Watch Library") { engine.rebuildWatchLibrary() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Listenify builds a fresh compressed snapshot of your library and sends it to the watch. The watch keeps its current library until the new one is imported and checked.")
        }
        .confirmationDialog("Unpair Apple Watch?", isPresented: $confirmUnpair, titleVisibility: .visible) {
            Button("Unpair Apple Watch", role: .destructive) {
                engine.unpair()
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This cuts the watch off and removes the music Listenify synced to it. To connect it again you must generate a new pairing code and type it on the watch. Apple's own watch pairing is not changed.")
        }
    }

    private var deviceSection: some View {
        Section("Device Information") {
            LCWInfoRow(title: "Name", value: engine.pairedWatch?.deviceName ?? "Apple Watch")
            if let model = engine.pairedWatch?.modelIdentifier, !model.isEmpty {
                LCWInfoRow(title: "Model", value: model)
            }
            LCWInfoRow(title: "Software", value: "watchOS \(engine.pairedWatch?.systemVersion ?? "—")")
            LCWInfoRow(title: "Listenify", value: (engine.pairedWatch?.appVersion ?? "").isEmpty ? "Unknown" : engine.pairedWatch?.appVersion ?? "")
            LCWInfoRow(title: "Connection", value: engine.session.connectionSummary)
            LCWInfoRow(title: "Pairing", value: engine.isPaired ? "Paired" : "Not paired")
            LCWInfoRow(title: "Protocol", value: "v\(WSEConstants.protocolVersion) · schema \(WSEConstants.schemaVersion)")
            LCWInfoRow(title: "Last successful sync", value: LCWFormatters.relative(engine.lastSyncAt))
        }
    }

    private var syncSection: some View {
        Section("Synchronization") {
            LCWInfoRow(title: "Current phase", value: engine.syncState.title)
            if let fraction = engine.transferFraction {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: fraction)
                        .tint(AppTheme.accent)
                    Text("\(LCWFormatters.bytes(engine.transferProgress.bytesTransferred)) of \(LCWFormatters.bytes(engine.transferProgress.bytesExpected))")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.subtle)
                }
            } else if engine.syncState.isWorking {
                HStack(spacing: AppSpacing.xs) {
                    ProgressView()
                    Text("Waiting for the Apple Watch to confirm.")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                }
            }
            LCWInfoRow(title: "Imported songs", value: "\(engine.importedSongCount)")
            LCWInfoRow(title: "Imported playlists", value: "\(engine.importedPlaylistCount)")
            LCWInfoRow(title: "Pending changes", value: "\(engine.pendingChangeCount)")
            LCWInfoRow(title: "Pending transfers", value: "\(engine.transferProgress.total - engine.transferProgress.completed - engine.transferProgress.failed)")
            LCWInfoRow(title: "Watch library revision", value: "\(engine.watchRevision)")
            LCWInfoRow(title: "iPhone library revision", value: "\(engine.libraryRevision)")
            if let error = engine.lastError ?? engine.state.syncStatus.lastError {
                LCWInfoRow(title: "Last error", value: error)
            }
        }
    }

    private var actionsSection: some View {
        Section("Actions") {
            Button {
                engine.syncNow()
            } label: {
                Label("Sync Now", systemImage: "arrow.triangle.2.circlepath")
            }
            Button {
                engine.rebuildWatchLibrary()
            } label: {
                Label("Rebuild Watch Library", systemImage: "arrow.clockwise")
            }
            Button {
                showDownloads = true
            } label: {
                Label("Manage Downloaded Music", systemImage: "arrow.down.circle")
            }
            Button {
                showArtwork = true
            } label: {
                Label("Manage Artwork Cache", systemImage: "photo.stack")
            }
            Button {
                showDiagnostics = true
            } label: {
                Label("Synchronization Diagnostics", systemImage: "waveform.path.ecg")
            }
        }
    }

    private var storageSection: some View {
        Section("Storage") {
            if let watch = engine.watchState {
                LCWInfoRow(title: "Available on watch", value: watch.availableStorageBytes > 0 ? LCWFormatters.bytes(watch.availableStorageBytes) : "Not reported yet")
                if let lastSync = watch.lastSyncAt {
                    LCWInfoRow(title: "Watch last sync", value: LCWFormatters.relative(lastSync))
                }
            } else {
                Text("The watch has not reported its storage yet. Nothing is estimated here.")
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
            }
            LCWInfoRow(title: "Pending audio transfers", value: "\(engine.downloadedAudioTasks.filter { $0.state != .complete && $0.state != .cancelled }.count)")
            LCWInfoRow(title: "Artwork cache", value: LCWFormatters.bytes(engine.artworkCacheBytes))
        }
    }

    private var unpairSection: some View {
        Section("Watch Access") {
            Button("Unpair Apple Watch", role: .destructive) {
                confirmUnpair = true
            }
        }
    }
}

// MARK: - Downloaded music

struct WSEDownloadedMusicView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var engine = WSEEngineCoordinator.shared
    @State private var confirmRemove: String?

    var body: some View {
        List {
            Section {
                if engine.downloadedAudioTasks.isEmpty {
                    Text("No eligible offline audio has been queued. Listenify only sends files it owns on this iPhone (imported files and downloaded copies).")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                } else {
                    ForEach(engine.downloadedAudioTasks) { task in
                        HStack(spacing: AppSpacing.sm) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(task.metadata["title"] ?? task.itemID ?? "Song")
                                    .font(.subheadline)
                                    .lineLimit(1)
                                Text("\(task.metadata["artist"] ?? "") · \(LCWFormatters.bytes(task.sizeBytes))")
                                    .font(.caption2)
                                    .foregroundStyle(AppTheme.subtle)
                                    .lineLimit(1)
                                Text(stateLabel(task.state))
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(task.state == .failed ? .orange : AppTheme.textAccent)
                            }
                            Spacer(minLength: 0)
                            Button(role: .destructive) {
                                confirmRemove = task.itemID
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Remove from watch")
                        }
                    }
                }
            } header: {
                Text("Watch Offline Audio")
            } footer: {
                Text("Removing an item removes Listenify's copy from the watch. It never removes the song from your library on this iPhone.")
            }
        }
        .navigationTitle("Downloaded Music")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
        .confirmationDialog("Remove from Apple Watch?", isPresented: Binding(get: { confirmRemove != nil }, set: { if !$0 { confirmRemove = nil } }), titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                if let id = confirmRemove {
                    engine.removeAudioDownload(itemID: id)
                }
                confirmRemove = nil
            }
            Button("Cancel", role: .cancel) { confirmRemove = nil }
        }
    }

    private func stateLabel(_ state: WSETransferState) -> String {
        switch state {
        case .pending: return "Waiting"
        case .queued: return "Queued"
        case .transferring: return "Transferring"
        case .awaitingAck: return "Waiting for watch confirmation"
        case .complete: return "On watch"
        case .failed: return "Failed — retried automatically"
        case .cancelled: return "Removed"
        }
    }
}

// MARK: - Artwork cache

struct WSEArtworkCacheView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var engine = WSEEngineCoordinator.shared
    @State private var confirmClear = false

    var body: some View {
        List {
            Section("Watch Artwork Cache") {
                LCWInfoRow(title: "Size", value: LCWFormatters.bytes(engine.artwork.totalBytes))
                LCWInfoRow(title: "Images", value: "\(engine.artwork.itemCount)")
                Button("Clear Artwork Cache", role: .destructive) {
                    confirmClear = true
                }
                .disabled(engine.artwork.itemCount == 0)
            }
            Section {
                Text("Watch artwork is downloaded on request at watch size, de-duplicated by content, and evicted oldest first when the cache reaches its limit.")
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
            }
        }
        .navigationTitle("Artwork Cache")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
        .onAppear { engine.artwork.refreshUsage() }
        .confirmationDialog("Clear Artwork Cache?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear Cache", role: .destructive) { engine.clearArtworkCache() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The watch asks for artwork again the next time it needs it.")
        }
    }
}
