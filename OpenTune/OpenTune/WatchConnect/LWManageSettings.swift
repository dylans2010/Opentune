import SwiftUI

/// "Manage Watch": Apple Watch controls on the iPhone. Every row drives a
/// real Listenify setting in WSEEngineCoordinator.
struct LWManageSettingsView: View {
    let accountID: String?

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: Library
    @State private var engine = WSEEngineCoordinator.shared
    @State private var showPairing = false
    @State private var confirmUnpair = false
    @State private var confirmRemoveAudio = false

    var body: some View {
        List {
            if engine.isPaired {
                deviceSection
                playbackAndStorageSection
                syncSection
                libraryRulesSection
                unpairSection
            } else {
                Section {
                    ContentUnavailableView(
                        "No Apple Watch Set Up",
                        systemImage: "applewatch",
                        description: Text("Pair an Apple Watch from Devices to manage it here.")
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
            LCWInfoRow(title: "Last successful sync", value: LCWFormatters.relative(engine.lastSyncAt))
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

    private var unpairSection: some View {
        Section("Watch Access") {
            Button("Unpair Apple Watch", role: .destructive) {
                confirmUnpair = true
            }
        }
    }

    // MARK: - Values and bindings

    private var audioLimitOptions: [Int64] {
        [1, 2, 4, 8, 16, 32].map { Int64($0) * 1_000_000_000 }
    }

    private var artworkLimitOptions: [Int64] {
        [50, 150, 300, 600].map { Int64($0) * 1_000_000 }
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
