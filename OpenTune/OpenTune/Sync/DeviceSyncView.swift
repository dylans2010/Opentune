import OpenTuneCore
import OpenTunesCloudKit
import SwiftUI

struct DeviceSyncView: View {
    @EnvironmentObject private var localSync: LocalSyncManager
    @EnvironmentObject private var cloud: CloudAccountServices

    var body: some View {
        List {
            LCWAppleWatchSection()
            AccountSyncSections(services: cloud)
            activePresenceSection
            pairedDevicesSection
            nearbyDevicesSection
            syncOptionsSection
        }
        .navigationTitle("Devices")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var activePresenceSection: some View {
        Section("Now Playing on Other Devices") {
            if localSync.activeRemotePresences.isEmpty {
                Label("No active playback on paired devices", systemImage: "hifispeaker.2")
                    .foregroundStyle(AppTheme.subtle)
            } else {
                ForEach(localSync.activeRemotePresences) { presence in
                    presenceRow(presence)
                }
            }
        }
    }

    private var pairedDevicesSection: some View {
        Section {
            if localSync.pairedDevices.isEmpty {
                Text("No paired devices yet.")
                    .foregroundStyle(AppTheme.subtle)
            } else {
                ForEach(localSync.pairedDevices) { device in
                    pairedDeviceRow(device)
                }
            }
        } header: {
            Text("Nearby Device Sync")
        } footer: {
            if let message = localSync.lastSyncMessage, !message.isEmpty {
                Text(message)
            } else {
                Text("Syncs songs, playlists, liked songs, and settings over local Wi-Fi.")
            }
        }
    }

    private var nearbyDevicesSection: some View {
        Section("Pair Nearby Device") {
            if localSync.unpairedDiscoveredPeers.isEmpty {
                HStack(spacing: AppSpacing.sm) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Searching on local Wi-Fi…")
                        .foregroundStyle(AppTheme.subtle)
                }
            } else {
                ForEach(localSync.unpairedDiscoveredPeers) { peer in
                    HStack(spacing: AppSpacing.md) {
                        Image(systemName: platformSymbol(peer.platform))
                            .foregroundStyle(AppTheme.textAccent)
                            .frame(width: 24)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(peer.name)
                                .font(.body.weight(.medium))
                            Text(platformLabel(peer.platform))
                                .font(.caption)
                                .foregroundStyle(AppTheme.subtle)
                        }

                        Spacer()

                        Button("Pair") {
                            _ = localSync.requestPair(with: peer)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }
            }
        }
    }

    private var syncOptionsSection: some View {
        Section("Nearby Sync Options") {
            Toggle("Sync Settings", isOn: $localSync.syncSettingsEnabled)
            Toggle("Share What's Playing", isOn: $localSync.sharePlayingEnabled)
        }
    }

    private func presenceRow(_ presence: RemotePlaybackPresence) -> some View {
        HStack(spacing: AppSpacing.md) {
            Image(systemName: platformSymbol(presence.platform))
                .font(.title3)
                .foregroundStyle(AppTheme.textAccent)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(presence.deviceName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.subtle)

                if let title = presence.title, !title.isEmpty {
                    Text(title)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                }

                if let artist = presence.artist, !artist.isEmpty {
                    Text(artist)
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                        .lineLimit(1)
                }
            }

            Spacer()

            Label(
                presence.isPlaying ? "Playing" : "Paused",
                systemImage: presence.isPlaying ? "play.fill" : "pause.fill"
            )
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                (presence.isPlaying ? AppTheme.accent : AppTheme.card).opacity(presence.isPlaying ? 0.18 : 1),
                in: Capsule()
            )
            .foregroundStyle(presence.isPlaying ? AppTheme.textAccent : AppTheme.subtle)
        }
    }

    private func pairedDeviceRow(_ device: PairedDevice) -> some View {
        HStack(spacing: AppSpacing.md) {
            Image(systemName: platformSymbol(device.platform))
                .foregroundStyle(AppTheme.textAccent)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 2) {
                Text(device.name)
                    .font(.body.weight(.medium))
                if let lastSyncedAt = device.lastSyncedAt {
                    Text("Synced \(lastSyncedAt.formatted(.relative(presentation: .named)))")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                } else {
                    Text("Paired \(device.pairedAt.formatted(.relative(presentation: .named)))")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                }
            }

            Spacer()

            Button {
                Task { await localSync.syncNow(with: device.id) }
            } label: {
                if localSync.isSyncing {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Text("Sync")
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(localSync.isSyncing)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button("Unpair", role: .destructive) {
                localSync.unpair(deviceID: device.id)
            }
        }
        .contextMenu {
            Button {
                Task { await localSync.syncNow(with: device.id) }
            } label: {
                Label("Sync Now", systemImage: "arrow.triangle.2.circlepath")
            }

            Button(role: .destructive) {
                localSync.unpair(deviceID: device.id)
            } label: {
                Label("Unpair", systemImage: "xmark.circle")
            }
        }
    }

    private func platformSymbol(_ platform: SyncDevicePlatform) -> String {
        switch platform {
        case .macOS: return "laptopcomputer"
        case .iOS: return "iphone"
        }
    }

    private func platformLabel(_ platform: SyncDevicePlatform) -> String {
        switch platform {
        case .macOS: return "Mac"
        case .iOS: return "iPhone"
        }
    }
}

/// Account sync and signed-in device management, shown inside Devices.
private struct AccountSyncSections: View {
    @ObservedObject var services: CloudAccountServices
    @State private var confirmRestore = false

    var body: some View {
        switch services.status {
        case .ready:
            if let model = services.cloudSyncModel {
                readySections(model: model)
            } else {
                Section("Account Sync") {
                    ProgressView("Preparing account sync…")
                }
            }
        case .connecting:
            Section("Account Sync") {
                HStack(spacing: AppSpacing.sm) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Connecting your Listenify account…")
                        .foregroundStyle(AppTheme.subtle)
                }
            }
        case .signedOut:
            Section("Account Sync") {
                Label("Sign in to sync playlists, settings and music intelligence across your devices.", systemImage: "icloud")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.subtle)
            }
        case .failed(let message):
            Section("Account Sync") {
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
                Button("Try Again") {
                    Task { await services.retry() }
                }
            }
        }
    }

    @ViewBuilder
    private func readySections(model: CloudSyncModel) -> some View {
        Section {
            LabeledContent("Status", value: statusText(model))
            LabeledContent("Last sync", value: lastSyncText(model))
            LabeledContent("Registered devices", value: "\(model.registeredDeviceCount)")
            Button {
                Task { await services.syncNow() }
            } label: {
                HStack {
                    Label("Sync Now", systemImage: "arrow.triangle.2.circlepath")
                    if model.isSyncing || services.isSyncing {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(model.isSyncing || services.isSyncing)
        } header: {
            Text("Account Sync")
        } footer: {
            Text("Playlists, settings and music intelligence follow your Listenify account.")
        }

        Section("Account Devices") {
            NavigationLink {
                ManageDevicesView(model: model.devicesModel)
            } label: {
                Label("Manage Signed-In Devices", systemImage: "laptopcomputer.and.iphone")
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
                    if model.isRestoring {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(model.isRestoring)
            if let progress = model.restorationProgress {
                LabeledContent("Restored stages", value: "\(progress.completedStages.count) of \(progress.totalStages)")
            }
            if let message = model.restorationMessage {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } footer: {
            Text("Restoration merges account data and never deletes unsynced changes.")
        }
        .confirmationDialog("Restore account data from the cloud?", isPresented: $confirmRestore, titleVisibility: .visible) {
            Button("Restore") {
                Task { await model.restoreFromCloud() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Existing unsynced changes are kept and merged; nothing is deleted.")
        }
        .task {
            await model.devicesModel.load()
            await model.refresh()
        }
    }

    private func statusText(_ model: CloudSyncModel) -> String {
        switch model.diagnostics?.syncStatus {
        case "syncing": return "Syncing…"
        case "offline": return "Offline — changes saved"
        case "failed": return "Needs attention"
        default: return "Up to date"
        }
    }

    private func lastSyncText(_ model: CloudSyncModel) -> String {
        guard let date = model.lastSyncFinishedAt ?? model.diagnostics?.lastSyncAt else {
            return "Not yet synced"
        }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}
