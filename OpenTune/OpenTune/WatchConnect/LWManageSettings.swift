import SwiftUI
import UIKit

/// "Manage Watch": full Apple Watch controls on the iPhone. Every row drives a
/// real Listenify setting or tool in WSEEngineCoordinator.
struct LWManageSettingsView: View {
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
    @State private var confirmRemoveAudio = false
    @State private var copiedReport = false

    var body: some View {
        List {
            if engine.isPaired {
                deviceSection
                playbackAndStorageSection
                syncSection
                libraryRulesSection
                toolsSection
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
        .navigationTitle("Manage Watch")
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
        .confirmationDialog("Rebuild Watch Library?", isPresented: $confirmRebuild, titleVisibility: .visible) {
            Button("Rebuild Watch Library") { engine.rebuildWatchLibrary() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Listenify builds a fresh compressed snapshot of your library and sends it to the watch. The watch keeps its current library until the new one is imported and checked.")
        }
        .confirmationDialog("Remove all audio from Apple Watch?", isPresented: $confirmRemoveAudio, titleVisibility: .visible) {
            Button("Remove All Audio", role: .destructive) { engine.removeAllAudioFromWatch() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Listenify removes its offline copies from the watch. Your library on this iPhone is not changed. Keep automatic downloading on to send eligible music again.")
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

    // MARK: - Sections

    private var deviceSection: some View {
        Section("Apple Watch") {
            HStack(alignment: .center, spacing: AppSpacing.sm) {
                LCWWatchDeviceImageView(
                    modelIdentifier: engine.pairedWatch?.modelIdentifier,
                    deviceName: engine.pairedWatch?.deviceName ?? "Apple Watch",
                    height: 72
                )
                VStack(alignment: .leading, spacing: 3) {
                    Text(engine.pairedWatch?.deviceName ?? "Apple Watch")
                        .font(.headline)
                    LCWStatusBadge(
                        text: engine.syncState.title,
                        isPositive: engine.syncState == .synchronized || engine.syncState == .paired
                    )
                }
                Spacer(minLength: 0)
            }
            LCWInfoRow(title: "Model", value: engine.pairedWatch?.modelIdentifier ?? "Unknown")
            LCWInfoRow(title: "watchOS version", value: engine.pairedWatch?.systemVersion ?? "—")
            LCWInfoRow(title: "Listenify version", value: (engine.pairedWatch?.appVersion ?? "").isEmpty ? "—" : engine.pairedWatch?.appVersion ?? "—")
            LCWInfoRow(title: "Library", value: "\(engine.importedSongCount) songs · \(engine.importedPlaylistCount) playlists")
            LCWInfoRow(title: "Connection", value: engine.session.connectionSummary)
            LCWInfoRow(title: "Protocol", value: "v\(WSEConstants.protocolVersion) · schema \(WSEConstants.schemaVersion)")
            LCWInfoRow(title: "Last successful sync", value: LCWFormatters.relative(engine.lastSyncAt))
            LCWInfoRow(title: "Watch storage free", value: watchFreeSpace)
        }
    }

    private var playbackAndStorageSection: some View {
        Section {
            Toggle("Stream Music from iPhone", isOn: Binding(
                get: { !engine.state.preferences.automatic.downloadNewEligibleMusic },
                set: { stream in
                    update { preferences in
                        preferences.automatic.downloadNewEligibleMusic = !stream
                        preferences.playbackMode = stream ? .companion : .independent
                        if stream {
                            preferences.syncedTrackIDs = []
                        }
                    }
                }
            ))
            Picker("Playback Mode", selection: Binding(
                get: { engine.state.preferences.playbackMode },
                set: { mode in update { $0.playbackMode = mode } }
            )) {
                ForEach(LCWPlaybackMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            Toggle("Download Eligible Music", isOn: preferenceBinding(\.automatic.downloadNewEligibleMusic))
            Toggle("Prefer Wi-Fi", isOn: preferenceBinding(\.automatic.preferWiFi))
            Toggle("Prefer While Charging", isOn: preferenceBinding(\.automatic.preferCharging))
            Toggle("Allow Cellular Transfers", isOn: preferenceBinding(\.automatic.allowCellular))
            Toggle("Automatic Storage Eviction", isOn: preferenceBinding(\.storage.automaticEviction))
            Toggle("Remove Old Downloads", isOn: preferenceBinding(\.storage.removeOldDownloads))
            Picker("Offline Audio Limit", selection: Binding(
                get: { engine.state.preferences.storage.audioLimitBytes },
                set: { value in update { $0.storage.audioLimitBytes = value } }
            )) {
                ForEach(audioLimitOptions, id: \.self) { bytes in
                    Text(LCWFormatters.bytes(bytes)).tag(bytes)
                }
            }
            Picker("Artwork Cache Limit", selection: Binding(
                get: { engine.state.preferences.storage.artworkLimitBytes },
                set: { value in update { $0.storage.artworkLimitBytes = value } }
            )) {
                ForEach(artworkLimitOptions, id: \.self) { bytes in
                    Text(LCWFormatters.bytes(bytes)).tag(bytes)
                }
            }
            Button(role: .destructive) {
                confirmRemoveAudio = true
            } label: {
                Label("Remove All Audio from Watch", systemImage: "trash")
            }
            .disabled(engine.downloadedAudioTasks.filter { $0.state == .complete }.isEmpty && engine.state.preferences.syncedTrackIDs.isEmpty)
        } header: {
            Text("Playback & Storage")
        } footer: {
            Text("Stream Music from iPhone keeps the watch storage empty: the iPhone plays the audio and the watch shows controls. Turn it off to download eligible audio to the watch for offline listening.")
        }
    }

    private var syncSection: some View {
        Section("Sync & Schedule") {
            Button {
                engine.syncNow()
            } label: {
                Label("Sync Now", systemImage: "arrow.triangle.2.circlepath")
            }
            Button {
                confirmRebuild = true
            } label: {
                Label("Rebuild Watch Library", systemImage: "arrow.clockwise")
            }
            Toggle("Automatic Watch Sync", isOn: Binding(
                get: { engine.state.preferences.automatic.automaticEnabled },
                set: { enabled in
                    update { preferences in
                        preferences.automatic.automaticEnabled = enabled
                    }
                    if enabled {
                        engine.syncToAvailableWatches()
                    }
                }
            ))
            LCWInfoRow(title: "Automatic pairing", value: engine.state.preferences.automatic.automaticEnabled ? "On · no code needed" : "Off")
            Button {
                engine.scheduledBackgroundSync()
            } label: {
                Label("Run 12-Hour Sync Check Now", systemImage: "clock.arrow.2.circlepath")
            }
            Button {
                engine.refreshWatchStatus()
            } label: {
                Label("Refresh Watch Status", systemImage: "antenna.radiowaves.left.and.right")
            }
            LCWInfoRow(title: "Schedule", value: "Every 12 hours")
            LCWInfoRow(title: "Next background refresh", value: nextRefreshLabel)
            LCWInfoRow(title: "Current phase", value: engine.syncState.title)
            LCWInfoRow(title: "Imported songs", value: "\(engine.importedSongCount)")
            LCWInfoRow(title: "Imported playlists", value: "\(engine.importedPlaylistCount)")
            LCWInfoRow(title: "Pending changes", value: "\(engine.pendingChangeCount)")
            LCWInfoRow(title: "Watch library revision", value: "\(engine.watchRevision)")
            LCWInfoRow(title: "iPhone library revision", value: "\(engine.libraryRevision)")
            if let error = engine.lastError ?? engine.state.syncStatus.lastError {
                LCWInfoRow(title: "Last error", value: error)
            }
        }
    }

    private var libraryRulesSection: some View {
        Section {
            Toggle("Sync Favourites", isOn: preferenceBinding(\.automatic.syncFavorites))
            Toggle("Sync Selected Playlists", isOn: preferenceBinding(\.automatic.syncSelectedPlaylists))
            Toggle("Sync Recently Played", isOn: preferenceBinding(\.automatic.syncRecentlyPlayed))
            Toggle("Sync Frequently Played", isOn: preferenceBinding(\.automatic.syncFrequentlyPlayed))
            Toggle("Sync New Music in Playlists", isOn: preferenceBinding(\.automatic.syncNewMusicInPlaylists))
            Toggle("Remove Deleted Songs from Playlists", isOn: preferenceBinding(\.automatic.removeDeletedFromPlaylists))
            Toggle("Sync Artwork", isOn: preferenceBinding(\.automatic.syncArtwork))
            Toggle("Sync Lyrics", isOn: preferenceBinding(\.automatic.syncLyrics))
            Toggle("Refresh Metadata", isOn: preferenceBinding(\.automatic.refreshMetadata))
        } header: {
            Text("Library Rules")
        } footer: {
            Text("These preferences are sent to the watch as soon as you change them. Bidirectional edits from the watch — favourites, history and playlists — are applied to your library on this iPhone.")
        }
    }

    private var toolsSection: some View {
        Section("Tools") {
            Button {
                showDownloads = true
            } label: {
                Label("Manage Downloaded Music", systemImage: "arrow.down.circle")
            }
            LCWInfoRow(title: "Offline audio on watch", value: "\(engine.downloadedAudioTasks.filter { $0.state == .complete }.count) songs")
            LCWInfoRow(title: "Pending audio transfers", value: "\(engine.downloadedAudioTasks.filter { $0.state != .complete && $0.state != .cancelled }.count)")
            Button {
                showArtwork = true
            } label: {
                Label("Manage Artwork Cache", systemImage: "photo.stack")
            }
            LCWInfoRow(title: "Artwork cache", value: "\(LCWFormatters.bytes(engine.artwork.totalBytes)) · \(engine.artwork.itemCount) images")
            Button(role: .destructive) {
                engine.clearArtworkCache()
            } label: {
                Label("Clear Artwork Cache", systemImage: "photo.badge.minus")
            }
            .disabled(engine.artwork.itemCount == 0)
            Button {
                showDiagnostics = true
            } label: {
                Label("Synchronization Diagnostics", systemImage: "waveform.path.ecg")
            }
            Button {
                UIPasteboard.general.string = diagnosticsReport
                copiedReport = true
            } label: {
                Label(copiedReport ? "Diagnostics Copied" : "Copy Diagnostics Report", systemImage: copiedReport ? "checkmark.circle" : "doc.on.doc")
            }
        }
    }

    private var unpairSection: some View {
        Section("Watch Access") {
            Button("Unpair Apple Watch", role: .destructive) {
                confirmUnpair = true
            }
        }
    }

    // MARK: - Values and bindings

    private var watchFreeSpace: String {
        guard let bytes = engine.watchState?.availableStorageBytes, bytes > 0 else {
            return "Not reported yet"
        }
        return LCWFormatters.bytes(bytes)
    }

    private var audioLimitOptions: [Int64] {
        [1, 2, 4, 8, 16, 32].map { Int64($0) * 1_000_000_000 }
    }

    private var artworkLimitOptions: [Int64] {
        [50, 150, 300, 600].map { Int64($0) * 1_000_000 }
    }

    private var nextRefreshLabel: String {
        guard engine.state.preferences.automatic.automaticEnabled else {
            return "Off"
        }
        let next = WSESyncScheduler.nextRunDate(from: engine.lastSyncAt ?? Date())
        return next.formatted(.relative(presentation: .named))
    }

    private var diagnosticsReport: String {
        var lines: [String] = []
        lines.append("Listenify Watch Diagnostics")
        lines.append("Generated: \(Date().formatted(.iso8601))")
        lines.append("Device: \(engine.pairedWatch?.deviceName ?? "Apple Watch")")
        lines.append("Model: \(engine.pairedWatch?.modelIdentifier ?? "Unknown")")
        lines.append("watchOS: \(engine.pairedWatch?.systemVersion ?? "—")")
        lines.append("Sync state: \(engine.syncState.title)")
        lines.append("Connection: \(engine.session.connectionSummary)")
        lines.append("Last sync: \(LCWFormatters.relative(engine.lastSyncAt))")
        lines.append("Imported: \(engine.importedSongCount) songs, \(engine.importedPlaylistCount) playlists")
        lines.append("Revisions: watch \(engine.watchRevision), iPhone \(engine.libraryRevision)")
        lines.append("Pending changes: \(engine.pendingChangeCount)")
        lines.append("Transfers: \(engine.transferProgress.completed) done, \(engine.transferProgress.failed) failed, \(engine.transferProgress.total) total")
        lines.append("Audio tasks: \(engine.downloadedAudioTasks.count)")
        lines.append("Artwork cache: \(engine.artwork.itemCount) images, \(engine.artwork.totalBytes) bytes")
        lines.append("Streaming from iPhone: \(!engine.state.preferences.automatic.downloadNewEligibleMusic)")
        lines.append("Automatic sync: \(engine.state.preferences.automatic.automaticEnabled)")
        lines.append("Playback mode: \(engine.state.preferences.playbackMode.title)")
        if let error = engine.lastError ?? engine.state.syncStatus.lastError {
            lines.append("Last error: \(error)")
        }
        return lines.joined(separator: "\n")
    }

    private func preferenceBinding(_ keyPath: WritableKeyPath<LCWSyncPreferences, Bool>) -> Binding<Bool> {
        Binding(
            get: { engine.state.preferences[keyPath: keyPath] },
            set: { newValue in
                update { $0[keyPath: keyPath] = newValue }
            }
        )
    }

    private func update(_ mutate: @escaping (inout LCWSyncPreferences) -> Void) {
        engine.updatePreferences(mutate)
        WSESyncScheduler.shared.scheduleNextIfNeeded()
    }
}
