import OpenTuneCore
import SwiftUI

struct DeviceSyncView: View {
    @EnvironmentObject private var localSync: LocalSyncManager
    @State private var sentPairingAlert: SentPairingPIN?

    private struct SentPairingPIN: Identifiable {
        let id = UUID()
        let deviceName: String
        let pin: String
    }

    var body: some View {
        List {
            activePresenceSection
            pairedDevicesSection
            nearbyDevicesSection
            syncOptionsSection
        }
        .navigationTitle("Device Sync")
        .navigationBarTitleDisplayMode(.inline)
        .alert(item: $sentPairingAlert) { info in
            Alert(
                title: Text("Pairing Code for \(info.deviceName)"),
                message: Text("Confirm PIN \(info.pin) on \(info.deviceName) to finish pairing."),
                dismissButton: .default(Text("OK"))
            )
        }
        .alert(
            "Pair with \(localSync.incomingPairRequest?.peer.name ?? "Device")?",
            isPresented: Binding(
                get: { localSync.incomingPairRequest != nil },
                set: { presented in
                    if !presented {
                        localSync.incomingPairRequest?.reject()
                    }
                }
            ),
            presenting: localSync.incomingPairRequest
        ) { request in
            Button("Pair") {
                request.accept()
            }
            Button("Decline", role: .cancel) {
                request.reject()
            }
        } message: { request in
            Text("Verify pairing PIN \(request.pin) matches what is shown on \(request.peer.name).")
        }
    }

    // MARK: - Sections

    private var activePresenceSection: some View {
        Section {
            if localSync.activeRemotePresences.isEmpty {
                Label("No active playback on paired devices", systemImage: "hifispeaker.2")
                    .foregroundStyle(AppTheme.subtle)
            } else {
                ForEach(localSync.activeRemotePresences) { presence in
                    presenceRow(presence)
                }
            }
        } header: {
            Text("Active on Your Other Devices")
        } footer: {
            Text("Playback stays independent on each device.")
        }
    }

    private var pairedDevicesSection: some View {
        Section {
            if localSync.pairedDevices.isEmpty {
                Text("No paired devices yet. Pair with a nearby Mac or iPhone below.")
                    .foregroundStyle(AppTheme.subtle)
            } else {
                ForEach(localSync.pairedDevices) { device in
                    pairedDeviceRow(device)
                }
            }
        } header: {
            Text("Paired Devices")
        } footer: {
            if let message = localSync.lastSyncMessage, !message.isEmpty {
                Text(message)
            } else {
                Text("Syncs songs, playlists, liked songs, and settings over local Wi-Fi.")
            }
        }
    }

    private var nearbyDevicesSection: some View {
        Section {
            if localSync.unpairedDiscoveredPeers.isEmpty {
                HStack(spacing: AppSpacing.sm) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Searching for Macs & iPhones on local Wi-Fi…")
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
                            let pin = localSync.requestPair(with: peer)
                            sentPairingAlert = SentPairingPIN(deviceName: peer.name, pin: pin)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }
            }
        } header: {
            Text("Nearby Devices")
        }
    }

    private var syncOptionsSection: some View {
        Section("Sync Options") {
            Toggle("Sync Settings", isOn: $localSync.syncSettingsEnabled)
            Toggle("Share What's Playing", isOn: $localSync.sharePlayingEnabled)
        }
    }

    // MARK: - Rows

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
                    Text("Sync Now")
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
