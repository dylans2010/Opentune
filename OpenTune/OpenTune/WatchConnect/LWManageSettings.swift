import Combine
import SwiftUI

/// "Manage Watch": Apple Watch controls on the iPhone. Every row drives a
/// real Listenify setting in WSEEngineCoordinator.
struct LWManageSettingsView: View {
    let accountID: String?

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: Library
    @State private var engine = WSEEngineCoordinator.shared
    @State private var watchLibrary = WLRECoordinator.shared
    @State private var showPairing = false
    @State private var confirmUnpair = false
    @State private var confirmRemoveAudio = false
    private let downloadRefreshTimer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        List {
            if engine.isPaired {
                if downloadToWatchEnabled {
                    liveDownloadSection
                }
                deviceSection
                playbackAndStorageSection
                syncSection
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
            watchLibrary.start(library: library)
            watchLibrary.refreshProgress()
        }
        .onReceive(downloadRefreshTimer) { _ in
            guard downloadToWatchEnabled else { return }
            watchLibrary.refreshProgress()
        }
        .fullScreenCover(isPresented: $showPairing) {
            LCWPairingSetupView(accountID: accountID)
                .environmentObject(library)
        }
        .confirmationDialog("Clear Downloaded Music?", isPresented: $confirmRemoveAudio, titleVisibility: .visible) {
            Button("Clear Downloaded Music", role: .destructive) { engine.removeAllAudioFromWatch() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Listenify removes every downloaded song from the watch. Your library on this iPhone is not changed.")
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
            Toggle("Server Stream", isOn: Binding(
                get: { engine.state.preferences.automatic.serverStream ?? true },
                set: { enabled in
                    update { preferences in
                        preferences.automatic.serverStream = enabled
                    }
                }
            ))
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
                    if stream {
                        // Keep Watch copies up to date so playback also works
                        // when the iPhone is asleep or out of range.
                        watchLibrary.start(library: library)
                        watchLibrary.setAutomaticDownloadEnabled(true)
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
            if engine.state.preferences.playbackMode == .independent {
                Toggle("Download to Watch", isOn: Binding(
                    get: { engine.state.preferences.automatic.downloadFullLibrary ?? false },
                    set: { enabled in
                        update { preferences in
                            preferences.automatic.downloadFullLibrary = enabled
                            if enabled {
                                preferences.automatic.downloadNewEligibleMusic = true
                            }
                        }
                        // Drive the real watch library replication engine, not
                        // only the preference: enabling starts downloads now.
                        watchLibrary.start(library: library)
                        watchLibrary.setAutomaticDownloadEnabled(enabled)
                        if enabled {
                            watchLibrary.downloadNow()
                        }
                        NSLog("WSE_TESTKIT downloadToWatch=%d", enabled ? 1 : 0)
                    }
                ))
            }
            Toggle("Download Eligible Music", isOn: preferenceBinding(\.automatic.downloadNewEligibleMusic))
            Toggle("Prefer Wi-Fi", isOn: preferenceBinding(\.automatic.preferWiFi))
            Toggle("Prefer While Charging", isOn: preferenceBinding(\.automatic.preferCharging))
            Toggle("Allow Cellular Transfers", isOn: preferenceBinding(\.automatic.allowCellular))
            Toggle("Automatic Storage Eviction", isOn: preferenceBinding(\.storage.automaticEviction))
            Picker("Download Limit", selection: Binding(
                get: { engine.state.preferences.storage.audioLimitBytes },
                set: { value in update { $0.storage.audioLimitBytes = value } }
            )) {
                ForEach(audioLimitOptions, id: \.self) { bytes in
                    Text(LCWFormatters.bytes(bytes)).tag(bytes)
                }
            }
            Button(role: .destructive) {
                confirmRemoveAudio = true
            } label: {
                Label("Clear Downloaded Music", systemImage: "trash")
            }
            .disabled(engine.downloadedAudioTasks.filter { $0.state != .cancelled }.isEmpty && engine.state.preferences.syncedTrackIDs.isEmpty)
        } header: {
            Text("Playback & Storage")
        } footer: {
            Text("Server Stream lets the Apple Watch search and resolve music directly from the server, even without this iPhone. Stream Music from iPhone streams your library from this iPhone to this Watch over the local connection, without internet for songs downloaded on this iPhone. With Independent Playback, Download to Watch downloads your full library to the watch in the background, even while the watch sleeps.")
        }
    }

    private var downloadToWatchEnabled: Bool {
        engine.state.preferences.playbackMode == .independent
            && (engine.state.preferences.automatic.downloadFullLibrary ?? false)
    }

    private var liveDownloadSection: some View {
        Section {
            WLRELiveDownloadCard(status: watchLibrary.liveStatus)
                .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                .listRowBackground(Color.clear)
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

/// Liquid Glass live status shown while Download to Watch is on. Every value
/// comes from the persisted replication ledger, so it reflects real progress
/// into the Apple Watch: current song, next song and overall progress.
struct WLRELiveDownloadCard: View {
    let status: WLRELiveDownloadStatus

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "applewatch.radiowaves.left.and.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.accent)
                Text("Downloading to Apple Watch")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.primaryText)
                Spacer(minLength: 0)
                if status.isActive {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(AppTheme.accent)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Current song")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(AppTheme.subtle)
                    .textCase(.uppercase)
                Text(status.currentTitle ?? status.phase)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(AppTheme.primaryText)
                    .lineLimit(1)
                if let artist = status.currentArtist, !artist.isEmpty {
                    Text(artist)
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                        .lineLimit(1)
                }
            }

            if let next = status.nextTitle, !next.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.right.circle")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textAccent)
                    Text("Next: \(next)")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                        .lineLimit(1)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: min(1, max(0, status.fraction)))
                    .tint(AppTheme.accent)
                HStack {
                    Text(status.total > 0 ? "\(status.completed) of \(status.total) songs" : status.phase)
                    Spacer(minLength: 0)
                    Text("\(Int((status.fraction * 100).rounded()))%")
                        .monospacedDigit()
                }
                .font(.caption2)
                .foregroundStyle(AppTheme.subtle)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlass(
            in: RoundedRectangle(cornerRadius: 24, style: .continuous),
            tint: AppTheme.accent.opacity(0.12)
        )
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("download-to-watch-live-card")
    }
}
