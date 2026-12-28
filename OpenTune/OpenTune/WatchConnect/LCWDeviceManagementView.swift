import SwiftUI

/// Apple Watch management inside Listenify Connect.
struct LCWDeviceManagementView: View {
    let accountID: String?

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: Library
    @State private var integration = LCWIntegrationCenter.shared
    @State private var showSetup = false
    @State private var confirmRemoval = false
    @State private var isWorking = false

    private var watch: LCWRegisteredWatch? { integration.registry.watch }

    var body: some View {
        List {
            if let watch {
                deviceSection(watch)
                musicSection(watch)
                playbackSection(watch)
                automaticSyncSection(watch)
                storageSection(watch)
                connectionSection(watch)
                watchAccessSection
            } else {
                ContentUnavailableView(
                    "No Apple Watch Set Up",
                    systemImage: "applewatch",
                    description: Text("Pair an Apple Watch from Listenify Connect to manage it here.")
                )
                Section {
                    Button("Pair Apple Watch") { showSetup = true }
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
            integration.coordinator.setAccountID(accountID)
            integration.coordinator.refreshConnection()
        }
        .fullScreenCover(isPresented: $showSetup) {
            LCWPairingSetupView(accountID: accountID)
                .environmentObject(library)
        }
        .confirmationDialog(
            "Revoke Watch Access?",
            isPresented: $confirmRemoval,
            titleVisibility: .visible
        ) {
            Button("Revoke Watch Access", role: .destructive) {
                integration.coordinator.revokeWatchAccess()
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This cuts the watch off and removes the music Listenify synced to it. To connect it again you must generate a new pairing code and type it on the watch. Apple's own watch pairing is not changed.")
        }
    }

    private var watchAccessSection: some View {
        Section {
            Button("Revoke Watch Access", role: .destructive) {
                confirmRemoval = true
            }
        } header: {
            Text("Watch Access")
        } footer: {
            Text("Revoking ends the Listenify connection. The watch must type a new pairing code to connect again.")
        }
    }

    // MARK: Sections

    private func deviceSection(_ watch: LCWRegisteredWatch) -> some View {
        Section("Device Information") {
            LCWInfoRow(title: "Name", value: watch.device.deviceName)
            if let model = watch.device.modelIdentifier, !model.isEmpty {
                LCWInfoRow(title: "Model", value: model)
            }
            LCWInfoRow(title: "Software", value: "watchOS \(watch.device.systemVersion)")
            LCWInfoRow(title: "Listenify", value: watch.device.appVersion.isEmpty ? "Unknown" : watch.device.appVersion)
            LCWInfoRow(title: "Connection", value: integration.connectivity.isReachable ? "Reachable" : "Not Reachable")
            LCWInfoRow(title: "Last Sync", value: LCWFormatters.relative(watch.lastSyncAt))
            LCWInfoRow(title: "Registration", value: watch.pairingState.title)
        }
    }

    private func musicSection(_ watch: LCWRegisteredWatch) -> some View {
        Section("Music") {
            LCWInfoRow(title: "Synced Playlists", value: "\(watch.preferences.syncedPlaylistIDs.count)")
            LCWInfoRow(title: "Synced Songs", value: "\(watch.preferences.syncedTrackIDs.count)")
            LCWInfoRow(title: "Verified Items", value: "\(watch.syncedItemCount)")
            LCWInfoRow(title: "Pending Transfers", value: "\(watch.pendingItemCount)")
            LCWInfoRow(title: "Failed Transfers", value: "\(watch.failedItemCount)")

            Button {
                runSync()
            } label: {
                HStack {
                    Text("Sync Now")
                    if isWorking { Spacer(); ProgressView() }
                }
            }
            .disabled(isWorking)

            Button("Retry Failed Transfers") {
                integration.coordinator.retrySync()
            }
            .disabled(watch.failedItemCount == 0)

            Button("Add Music…") { showSetup = true }
            Button("Remove Music from Watch", role: .destructive) {
                integration.coordinator.commitMusicSelection(trackIDs: [], playlistIDs: [])
                integration.coordinator.syncNow()
            }
        }
    }

    private func playbackSection(_ watch: LCWRegisteredWatch) -> some View {
        Section("Playback") {
            LCWInfoRow(title: "Mode", value: watch.playbackMode.title)
            if let capabilities = watch.capabilities {
                LCWInfoRow(title: "Companion Playback", value: capabilities.supportsCompanionPlayback ? "Supported" : "Unavailable")
                LCWInfoRow(title: "Independent Playback", value: capabilities.supportsIndependentPlayback ? "Supported" : "Not Available")
                LCWInfoRow(title: "Streaming", value: capabilities.supportsStreaming ? "Supported" : "Not Available")
                LCWInfoRow(title: "Offline Playback", value: capabilities.supportsOfflinePlayback ? "Supported" : "Unavailable")
                if !capabilities.audioRouteKinds.isEmpty {
                    LCWInfoRow(title: "Audio Routes", value: capabilities.audioRouteKinds.joined(separator: ", "))
                }
            } else {
                Text("The watch has not reported its playback capabilities yet.")
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
            }
            Picker("Playback Mode", selection: Binding(
                get: { watch.playbackMode },
                set: { newMode in
                    integration.coordinator.choosePlaybackMode(newMode)
                    integration.registry.update { $0.playbackMode = newMode }
                }
            )) {
                ForEach(LCWPlaybackMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
        }
    }

    private func automaticSyncSection(_ watch: LCWRegisteredWatch) -> some View {
        let automatic = watch.preferences.automatic
        return Section("Automatic Synchronization") {
            LCWInfoRow(title: "Automatic Sync", value: automatic.automaticEnabled ? "On" : "Off")
            LCWInfoRow(title: "Selected Collections", value: collectionSummary(automatic))
            LCWInfoRow(title: "Eligible Downloads", value: automatic.downloadNewEligibleMusic ? "On" : "Off")
            LCWInfoRow(title: "Artwork", value: automatic.syncArtwork ? "On" : "Off")
            LCWInfoRow(title: "Metadata", value: automatic.refreshMetadata ? "On" : "Off")
            LCWInfoRow(title: "Network", value: networkSummary(automatic))
            LCWInfoRow(title: "Charging", value: automatic.preferCharging ? "Preferred" : "Not Required")
        }
    }

    private func storageSection(_ watch: LCWRegisteredWatch) -> some View {
        Section("Storage") {
            if let report = watch.storage {
                LCWInfoRow(title: "Downloaded Audio", value: LCWFormatters.bytes(report.audioBytes))
                LCWInfoRow(title: "Artwork Cache", value: LCWFormatters.bytes(report.artworkBytes))
                LCWInfoRow(title: "Metadata", value: LCWFormatters.bytes(report.metadataBytes))
                LCWInfoRow(title: "Available On Watch", value: LCWFormatters.bytes(report.availableBytes))
                LCWInfoRow(title: "Reported", value: LCWFormatters.relative(report.reportedAt))
            } else {
                Text("The watch has not reported its storage yet. Nothing is estimated here.")
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
            }
            LCWInfoRow(title: "Audio Limit", value: LCWFormatters.bytes(watch.preferences.storage.audioLimitBytes))
            LCWInfoRow(title: "Artwork Limit", value: LCWFormatters.bytes(watch.preferences.storage.artworkLimitBytes))
            Button("Request Watch State") {
                integration.coordinator.requestWatchState()
            }
        }
    }

    private func connectionSection(_ watch: LCWRegisteredWatch) -> some View {
        Section("Connection") {
            Button("Refresh Connection") {
                integration.coordinator.refreshConnection()
            }
            Button("Repair Connection") {
                integration.coordinator.retrySync()
                integration.coordinator.refreshConnection()
            }
            Button("Request Watch State") {
                integration.coordinator.requestWatchState()
            }
            Button("Set Up Again") {
                integration.coordinator.setUpAgain()
                showSetup = true
            }
            Button("Remove Apple Watch", role: .destructive) {
                confirmRemoval = true
            }
        }
    }

    private func runSync() {
        guard !isWorking else { return }
        isWorking = true
        Task {
            let input = await LCWAppleWatchInputBuilder.make(library: library, coordinator: integration.coordinator)
            integration.coordinator.syncNow(input: input)
            isWorking = false
        }
    }

    private func collectionSummary(_ automatic: LCWAutoSyncPreferences) -> String {
        var items: [String] = []
        if automatic.syncFavorites { items.append("Favorites") }
        if automatic.syncSelectedPlaylists { items.append("Playlists") }
        if automatic.syncRecentlyPlayed { items.append("Recent") }
        if automatic.syncFrequentlyPlayed { items.append("Frequent") }
        return items.isEmpty ? "None" : items.joined(separator: ", ")
    }

    private func networkSummary(_ automatic: LCWAutoSyncPreferences) -> String {
        if automatic.preferWiFi { return automatic.allowCellular ? "Wi-Fi first, cellular allowed" : "Wi-Fi Only" }
        return automatic.allowCellular ? "Wi-Fi Or Cellular" : "Any Network"
    }
}
