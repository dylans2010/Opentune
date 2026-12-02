import OpenTuneCore
import SwiftUI

struct MacDeviceSyncView: View {
    @EnvironmentObject private var syncManager: MacLocalSyncManager
    @EnvironmentObject private var settings: MacSettingsStore
    @EnvironmentObject private var player: MacPlayer

    @State private var syncingDeviceID: String?
    @State private var syncError: String?

    @State private var outgoingPairPeer: DiscoveredSyncPeer?
    @State private var outgoingPairPIN: String = ""

    @State private var enteredPIN: String = ""
    @State private var pinMismatchError: String?

    private var activePresences: [RemotePlaybackPresence] {
        syncManager.remotePresences.values
            .filter { $0.title != nil || $0.videoId != nil }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    private var unpairedPeers: [DiscoveredSyncPeer] {
        let pairedIDs = Set(syncManager.pairedDevices.map(\.id))
        return syncManager.discoveredPeers.filter { !pairedIDs.contains($0.deviceID) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MacSpacing.xl) {
                headerSection

                if let status = syncError ?? syncManager.lastSyncStatus, !status.isEmpty {
                    statusBanner(status, isError: syncError != nil)
                }

                liveDevicesSection
                pairedDevicesSection
                nearbyDevicesSection
                preferencesSection
            }
            .padding(MacSpacing.xl)
            .frame(maxWidth: 920, alignment: .leading)
        }
        .background(MacTheme.background)
        .onAppear {
            if !syncManager.isRunning {
                syncManager.start()
            }
        }
        .alert(
            "Pairing with \(outgoingPairPeer?.name ?? "Device")",
            isPresented: Binding(
                get: { outgoingPairPeer != nil },
                set: { if !$0 { outgoingPairPeer = nil } }
            )
        ) {
            Button("OK", role: .cancel) {
                outgoingPairPeer = nil
            }
        } message: {
            Text("Confirm this 6-digit PIN on \(outgoingPairPeer?.name ?? "the other device"):\n\n\(outgoingPairPIN)")
        }
        .sheet(item: Binding(
            get: { syncManager.incomingPairRequest },
            set: { if $0 == nil { syncManager.rejectPairRequest() } }
        )) { request in
            IncomingPairRequestSheet(
                request: request,
                enteredPIN: $enteredPIN,
                pinMismatchError: $pinMismatchError,
                onAccept: {
                    if enteredPIN.trimmingCharacters(in: .whitespacesAndNewlines) == request.pin {
                        pinMismatchError = nil
                        enteredPIN = ""
                        syncManager.acceptPairRequest()
                    } else {
                        pinMismatchError = "The PIN does not match. Check the 6-digit code shown on \(request.peer.name)."
                    }
                },
                onReject: {
                    pinMismatchError = nil
                    enteredPIN = ""
                    syncManager.rejectPairRequest()
                }
            )
        }
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(alignment: .center, spacing: MacSpacing.md) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Device Sync")
                    .font(MacType.pageTitle)
                    .foregroundStyle(MacTheme.primaryText)

                Text("Pair your iPhone, iPad, or Mac over your local network to sync your library and see what's playing.")
                    .font(.subheadline)
                    .foregroundStyle(MacTheme.subtle)
            }

            Spacer()

            HStack(spacing: MacSpacing.xs) {
                Circle()
                    .fill(syncManager.isRunning ? MacTheme.success : MacTheme.subtle)
                    .frame(width: 8, height: 8)
                Text(syncManager.isRunning ? "Discoverable" : "Offline")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(MacTheme.subtle)
            }
            .padding(.horizontal, MacSpacing.sm)
            .padding(.vertical, 6)
            .macGlassCapsule()
        }
    }

    private func statusBanner(_ message: String, isError: Bool) -> some View {
        HStack(spacing: MacSpacing.sm) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? MacTheme.destructive : MacTheme.accent)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(MacTheme.primaryText)
            Spacer()
            if isError {
                Button("Dismiss") {
                    syncError = nil
                }
                .buttonStyle(.plain)
                .font(.caption.weight(.medium))
                .foregroundStyle(MacTheme.subtle)
            }
        }
        .padding(MacSpacing.sm)
        .macGlassCard(cornerRadius: MacRadius.md, tint: isError ? MacTheme.destructive.opacity(0.12) : nil)
    }

    // MARK: - Live on Your Devices

    private var liveDevicesSection: some View {
        VStack(alignment: .leading, spacing: MacSpacing.sm) {
            Text("Live on Your Devices")
                .font(MacType.sectionHeading)
                .foregroundStyle(MacTheme.primaryText)

            if activePresences.isEmpty {
                HStack(spacing: MacSpacing.sm) {
                    Image(systemName: "hifispeaker.2")
                        .font(.title3)
                        .foregroundStyle(MacTheme.subtle)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("No Active Remote Playback")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(MacTheme.primaryText)
                        Text("When a paired device plays music, it appears here while your Mac plays independently.")
                            .font(.caption)
                            .foregroundStyle(MacTheme.subtle)
                    }
                    Spacer()
                }
                .padding(MacSpacing.md)
                .macGlassCard(cornerRadius: MacRadius.md)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: MacSpacing.md)], spacing: MacSpacing.md) {
                    ForEach(activePresences) { presence in
                        presenceCard(presence)
                    }
                }
            }
        }
    }

    private func presenceCard(_ presence: RemotePlaybackPresence) -> some View {
        VStack(alignment: .leading, spacing: MacSpacing.sm) {
            HStack(spacing: MacSpacing.xs) {
                Image(systemName: presence.platform == .iOS ? "iphone" : "laptopcomputer")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(MacTheme.accent)
                Text(presence.deviceName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(MacTheme.textAccent)
                    .lineLimit(1)

                Spacer()

                if presence.isPlaying {
                    MacLiveEqualizerView(isAnimating: true, color: MacTheme.accent, barWidth: 2.5, maxHeight: 12)
                } else {
                    Text("Paused")
                        .font(.caption2)
                        .foregroundStyle(MacTheme.subtle)
                }
            }

            HStack(spacing: MacSpacing.sm) {
                MacArtworkImage(url: presence.thumbnailURL, size: 54, cornerRadius: MacRadius.sm)

                VStack(alignment: .leading, spacing: 2) {
                    Text(presence.title ?? "Unknown Track")
                        .font(MacType.songTitle)
                        .foregroundStyle(MacTheme.primaryText)
                        .lineLimit(1)

                    Text(presence.artist ?? "")
                        .font(MacType.artist)
                        .foregroundStyle(MacTheme.subtle)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }

            if presence.duration > 0 {
                ProgressView(value: min(max(presence.position, 0), presence.duration), total: presence.duration)
                    .tint(MacTheme.accent)
            }

            if let videoId = presence.videoId, let title = presence.title {
                HStack {
                    Spacer()
                    Button {
                        let song = Song(
                            videoId: videoId,
                            title: title,
                            artist: presence.artist ?? "",
                            thumbnailUrl: presence.thumbnailURL
                        )
                        player.play(song)
                    } label: {
                        Label("Play on This Mac", systemImage: "play.fill")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(MacGlassButtonStyle(tint: MacTheme.accent.opacity(0.2)))
                }
            }
        }
        .padding(MacSpacing.md)
        .macGlassCard(cornerRadius: MacRadius.md)
    }

    // MARK: - Paired Devices

    private var pairedDevicesSection: some View {
        VStack(alignment: .leading, spacing: MacSpacing.sm) {
            Text("Paired Devices")
                .font(MacType.sectionHeading)
                .foregroundStyle(MacTheme.primaryText)

            if syncManager.pairedDevices.isEmpty {
                HStack(spacing: MacSpacing.sm) {
                    Image(systemName: "laptopcomputer.and.iphone")
                        .font(.title3)
                        .foregroundStyle(MacTheme.subtle)
                    Text("No paired devices yet. Select a nearby device below to pair with a 6-digit PIN.")
                        .font(.subheadline)
                        .foregroundStyle(MacTheme.subtle)
                    Spacer()
                }
                .padding(MacSpacing.md)
                .macGlassCard(cornerRadius: MacRadius.md)
            } else {
                VStack(spacing: MacSpacing.xs) {
                    ForEach(syncManager.pairedDevices) { device in
                        pairedDeviceRow(device)
                    }
                }
            }
        }
    }

    private func pairedDeviceRow(_ device: PairedDevice) -> some View {
        HStack(spacing: MacSpacing.md) {
            Image(systemName: device.platform == .iOS ? "iphone" : "laptopcomputer")
                .font(.title2)
                .foregroundStyle(MacTheme.accent)
                .frame(width: 32)

            VStack(alignment: .leading, spacing: 2) {
                Text(device.name)
                    .font(MacType.songTitle)
                    .foregroundStyle(MacTheme.primaryText)

                if let lastSynced = device.lastSyncedAt {
                    Text("Last synced \(lastSynced.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption)
                        .foregroundStyle(MacTheme.subtle)
                } else {
                    Text("Paired \(device.pairedAt.formatted(date: .abbreviated, time: .omitted)) · Not synced yet")
                        .font(.caption)
                        .foregroundStyle(MacTheme.subtle)
                }
            }

            Spacer()

            Button {
                syncError = nil
                syncingDeviceID = device.id
                Task {
                    do {
                        try await syncManager.syncNow(with: device.id)
                    } catch {
                        syncError = error.localizedDescription
                    }
                    syncingDeviceID = nil
                }
            } label: {
                if syncingDeviceID == device.id {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 72)
                } else {
                    Label("Sync Now", systemImage: "arrow.triangle.2.circlepath")
                        .font(.subheadline.weight(.medium))
                }
            }
            .buttonStyle(MacGlassButtonStyle(tint: MacTheme.accent.opacity(0.2)))
            .disabled(syncingDeviceID == device.id)
            .help("Sync songs, playlists, liked tracks, and settings")

            Button(role: .destructive) {
                syncManager.unpair(deviceID: device.id)
            } label: {
                Text("Unpair")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(MacTheme.destructive)
            }
            .buttonStyle(MacGlassButtonStyle())
        }
        .padding(MacSpacing.md)
        .macGlassCard(cornerRadius: MacRadius.md)
    }

    // MARK: - Nearby Devices

    private var nearbyDevicesSection: some View {
        VStack(alignment: .leading, spacing: MacSpacing.sm) {
            HStack(spacing: MacSpacing.xs) {
                Text("Nearby Devices")
                    .font(MacType.sectionHeading)
                    .foregroundStyle(MacTheme.primaryText)

                if syncManager.isRunning {
                    ProgressView()
                        .controlSize(.mini)
                }
            }

            if unpairedPeers.isEmpty {
                HStack(spacing: MacSpacing.sm) {
                    Image(systemName: "wifi")
                        .font(.title3)
                        .foregroundStyle(MacTheme.subtle)
                    Text("Searching for OpenTune on nearby Apple devices…")
                        .font(.subheadline)
                        .foregroundStyle(MacTheme.subtle)
                    Spacer()
                }
                .padding(MacSpacing.md)
                .macGlassCard(cornerRadius: MacRadius.md)
            } else {
                VStack(spacing: MacSpacing.xs) {
                    ForEach(unpairedPeers) { peer in
                        HStack(spacing: MacSpacing.md) {
                            Image(systemName: peer.platform == .iOS ? "iphone" : "laptopcomputer")
                                .font(.title2)
                                .foregroundStyle(MacTheme.subtle)
                                .frame(width: 32)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(peer.name)
                                    .font(MacType.songTitle)
                                    .foregroundStyle(MacTheme.primaryText)
                                Text(peer.platform == .iOS ? "iPhone / iPad" : "Mac")
                                    .font(.caption)
                                    .foregroundStyle(MacTheme.subtle)
                            }

                            Spacer()

                            Button("Pair") {
                                let pin = syncManager.requestPair(with: peer)
                                outgoingPairPIN = pin
                                outgoingPairPeer = peer
                            }
                            .buttonStyle(MacGlassButtonStyle(tint: MacTheme.accent.opacity(0.25)))
                        }
                        .padding(MacSpacing.md)
                        .macGlassCard(cornerRadius: MacRadius.md)
                    }
                }
            }
        }
    }

    // MARK: - Sync Preferences

    private var preferencesSection: some View {
        VStack(alignment: .leading, spacing: MacSpacing.sm) {
            Text("Sync Preferences")
                .font(MacType.sectionHeading)
                .foregroundStyle(MacTheme.primaryText)

            VStack(spacing: 0) {
                Toggle(isOn: $settings.syncSettingsEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Sync Settings")
                            .font(MacType.songTitle)
                        Text("Include playback speed, autoplay, animated background, and appearance preferences when syncing.")
                            .font(.caption)
                            .foregroundStyle(MacTheme.subtle)
                    }
                }
                .padding(MacSpacing.md)

                Divider()
                    .opacity(0.4)

                Toggle(isOn: $settings.sharePresence) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Share What's Playing on This Mac")
                            .font(MacType.songTitle)
                        Text("Broadcast your current track to paired devices on the same local network.")
                            .font(.caption)
                            .foregroundStyle(MacTheme.subtle)
                    }
                }
                .padding(MacSpacing.md)
            }
            .macGlassCard(cornerRadius: MacRadius.md)
        }
    }
}

private struct IncomingPairRequestSheet: View {
    let request: LocalSyncTransport.IncomingPairRequest
    @Binding var enteredPIN: String
    @Binding var pinMismatchError: String?
    let onAccept: () -> Void
    let onReject: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: MacSpacing.md) {
            HStack(spacing: MacSpacing.sm) {
                Image(systemName: request.peer.platform == .iOS ? "iphone" : "laptopcomputer")
                    .font(.title)
                    .foregroundStyle(MacTheme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Pair with \(request.peer.name)?")
                        .font(MacType.cardTitle)
                    Text("Enter the 6-digit PIN shown on \(request.peer.name) to confirm pairing.")
                        .font(.subheadline)
                        .foregroundStyle(MacTheme.subtle)
                }
            }

            TextField("6-digit PIN", text: $enteredPIN)
                .textFieldStyle(.roundedBorder)
                .font(.title3.monospacedDigit())
                .onSubmit(onAccept)

            if let pinMismatchError {
                Text(pinMismatchError)
                    .font(.caption)
                    .foregroundStyle(MacTheme.destructive)
            }

            HStack {
                Spacer()
                Button("Decline", role: .cancel, action: onReject)
                Button("Pair", action: onAccept)
                    .buttonStyle(.borderedProminent)
                    .tint(MacTheme.accent)
                    .disabled(enteredPIN.trimmingCharacters(in: .whitespacesAndNewlines).count != 6)
            }
        }
        .padding(MacSpacing.lg)
        .frame(width: 380)
    }
}
