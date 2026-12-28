import OpenTuneCore
import SwiftUI

/// Full-screen Apple Watch setup. One state machine, one host: each step reads
/// only what the coordinator really reports.
struct LCWPairingSetupView: View {
    let accountID: String?

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: Library
    @State private var coordinator = LCWPairingCoordinator.shared
    @State private var integration = LCWIntegrationCenter.shared

    var body: some View {
        NavigationStack {
            Group {
                switch coordinator.state {
                case .notConfigured, .revoked:
                    LCWDeviceConfirmationView(onCancel: {
                        coordinator.cancelSetup()
                        dismiss()
                    })
                case .checkingSystemPairing, .watchNotPaired, .watchAppNotInstalled, .waitingForWatch:
                    LCWDeviceDiscoveryView(onContinue: { dismiss() })
                case .handshakeStarted:
                    LCWPairingConnectingView(onCancel: { dismiss() })
                case .awaitingConfirmation:
                    LCWDeviceConfirmationView(onCancel: {
                        coordinator.cancelSetup()
                        dismiss()
                    })
                case .authorizingAccount, .registeringDevice:
                    LCWAccountAuthorizationView(accountID: accountID, onCancel: { dismiss() })
                case .configuringPlayback:
                    LCWPlaybackModeSelectionView(onChoose: { coordinator.choosePlaybackMode($0) })
                case .selectingMusic:
                    LCWMusicSelectionView(onCommit: { tracks, playlists in
                        coordinator.commitMusicSelection(trackIDs: tracks, playlistIDs: playlists)
                    }, onSkip: {
                        coordinator.commitMusicSelection(trackIDs: [], playlistIDs: [])
                    })
                case .configuringAutomaticSync:
                    LCWAutomaticSyncView(onCommit: { coordinator.commitAutomaticSync($0) })
                case .configuringStorage:
                    LCWStorageConfigurationView(availableBytes: coordinator.watchCapabilities?.availableStorageBytes ?? 0, onCommit: { coordinator.commitStorage($0) })
                case .preparingSync:
                    LCWSyncPreparationView(makeInput: { await LCWAppleWatchInputBuilder.make(library: library, coordinator: coordinator) }, onPrepared: { input in
                        coordinator.prepareSync(input: input)
                    })
                case .syncing, .verifying:
                    LCWSyncProgressView(onContinueInBackground: { dismiss() }, onCancel: { dismiss() })
                case .paired, .pairedWithPendingSync:
                    LCWSetupFinishedView(accountID: accountID, onDone: { dismiss() })
                case .disconnected, .authorizationExpired, .recoverableFailure:
                    LCWSetupErrorView(onRetry: { coordinator.recoverFromFailure() }, onClose: { dismiss() })
                }
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        if coordinator.state.needsSetup {
                            coordinator.cancelSetup()
                        }
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(AppTheme.subtle)
                            .frame(width: 30, height: 30)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .accessibilityLabel("Close")
                }
            }
        }
        .interactiveDismissDisabled(coordinator.state == .syncing)
        .task {
            coordinator.setAccountID(accountID)
            if coordinator.isPaired {
                coordinator.resumeSetup()
            } else if coordinator.confirmationCode == nil {
                coordinator.beginSetup()
            }
        }
    }
}

// MARK: - Welcome

struct LCWWelcomeView: View {
    let onStart: () -> Void
    let onNotNow: () -> Void

    var body: some View {
        LCWSetupPage(
            stage: .connect,
            title: "Listenify, on your wrist",
            subtitle: "Bring your library, your playlists and your playback controls to Apple Watch."
        ) {
            LCWGlowSymbol(symbol: "applewatch", secondarySymbol: "music.note", size: 92)

            VStack(spacing: 0) {
                LCWFeatureRow(
                    symbol: "play.circle.fill",
                    title: "Control playback",
                    detail: "Play, pause and skip what is playing on your iPhone."
                )
                featureDivider
                LCWFeatureRow(
                    symbol: "square.stack.fill",
                    title: "Browse your library",
                    detail: "Playlists, liked songs and your queue."
                )
                featureDivider
                LCWFeatureRow(
                    symbol: "quote.bubble.fill",
                    title: "Read lyrics",
                    detail: "Synchronized lyrics, line by line."
                )
                featureDivider
                LCWFeatureRow(
                    symbol: "arrow.down.circle.fill",
                    title: "Listen offline",
                    detail: "Keep eligible music on the watch for when the iPhone is away."
                )
            }
            .lcwCard(padding: 0)

            Text("Independent playback is offered only when the content may legally live on the watch. Otherwise the watch plays through your iPhone.")
                .font(.caption)
                .foregroundStyle(AppTheme.subtle)
                .fixedSize(horizontal: false, vertical: true)
        } footer: {
            Button("Get Started", action: onStart)
                .buttonStyle(LCWProminentButtonStyle())
            Button("Not Now", action: onNotNow)
                .buttonStyle(LCWQuietButtonStyle())
        }
    }

    private var featureDivider: some View {
        Rectangle()
            .fill(AppTheme.subtle.opacity(0.12))
            .frame(height: 0.5)
            .padding(.leading, 50)
    }
}

// MARK: - Discovery

struct LCWDeviceDiscoveryView: View {
    let onContinue: () -> Void

    @State private var coordinator = LCWPairingCoordinator.shared
    @State private var connectivity = LCWConnectivityManager.shared

    private var isReady: Bool {
        connectivity.activation == .active && connectivity.isWatchPaired
    }

    var body: some View {
        LCWSetupPage(
            stage: .connect,
            title: isReady ? "Watch found" : "Find your Apple Watch",
            subtitle: isReady
                ? "Listenify and the watch are ready to connect."
                : "Pair your watch in Apple's Watch app first."
        ) {
            statusCard

            if connectivity.isWatchPaired && !connectivity.isWatchAppInstalled {
                LCWInstallationView()
            }

            Text("Setup works by a code, not by an installation flag. When Listenify is open on the watch, it receives the code even if iOS still reports the app as not installed.")
                .font(.caption2)
                .foregroundStyle(AppTheme.subtle)
                .fixedSize(horizontal: false, vertical: true)
        } footer: {
            Button("Check Again") {
                coordinator.refreshSystemPairing()
            }
            .buttonStyle(LCWProminentButtonStyle())

            Button("Done", action: onContinue)
                .buttonStyle(LCWQuietButtonStyle())
        }
        .task { coordinator.refreshSystemPairing() }
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            HStack(spacing: AppSpacing.sm) {
                statusSymbol
                VStack(alignment: .leading, spacing: 2) {
                    Text(connectivity.connectionSummary)
                        .font(.subheadline.weight(.semibold))
                    Text(hint)
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: AppSpacing.sm) {
                checkRow("Paired in Watch app", isOn: connectivity.isWatchPaired)
                checkRow("Listenify reachable", isOn: connectivity.isReachable)
            }
        }
        .lcwCard()
    }

    @ViewBuilder private var statusSymbol: some View {
        if isReady {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 26))
                .foregroundStyle(AppTheme.accent)
        } else if connectivity.activation == .unknown || connectivity.activation == .notActivated {
            ProgressView()
                .frame(width: 26, height: 26)
        } else {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 26))
                .foregroundStyle(.orange)
        }
    }

    private func checkRow(_ title: String, isOn: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: isOn ? "checkmark" : "circle.dashed")
                .font(.caption2.weight(.bold))
            Text(title)
                .font(.caption2)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .foregroundStyle(isOn ? AppTheme.textAccent : AppTheme.subtle)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background((isOn ? AppTheme.accent : AppTheme.subtle).opacity(0.12), in: Capsule())
    }

    private var hint: String {
        switch connectivity.activation {
        case .unsupported:
            return "This device cannot use Watch Connectivity."
        case .unknown, .notActivated, .inactive:
            return "Activating the watch connection."
        case .active:
            if !connectivity.isWatchPaired {
                return "Open the Apple Watch app on this iPhone and pair your watch first."
            }
            if !connectivity.isReachable {
                return "Open Listenify on the watch, then tap Check Again."
            }
            return "Starting a secure Listenify session with the watch."
        }
    }
}

// MARK: - Installation

struct LCWInstallationView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            HStack(spacing: AppSpacing.sm) {
                LCWIconTile(symbol: "square.and.arrow.down", size: 34)
                Text("Install Listenify on Apple Watch")
                    .font(.subheadline.weight(.semibold))
            }

            VStack(alignment: .leading, spacing: 6) {
                instruction(1, "Open the Apple Watch app on this iPhone.")
                instruction(2, "Tap Available Apps, then Install next to Listenify.")
                instruction(3, "Keep the watch on its charger until the install finishes.")
            }
        }
        .lcwCard()
    }

    private func instruction(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: AppSpacing.xs) {
            Text("\(number)")
                .font(.caption2.weight(.bold))
                .foregroundStyle(AppTheme.accent)
                .frame(width: 18, height: 18)
                .background(AppTheme.accent.opacity(0.14), in: Circle())
            Text(text)
                .font(.caption)
                .foregroundStyle(AppTheme.subtle)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Connecting + confirmation

/// The six-digit code, shown the same way on both setup screens.
private struct LCWCodeCard: View {
    let code: String?
    let caption: String

    var body: some View {
        VStack(spacing: AppSpacing.xs) {
            Text("Pairing code")
                .font(.caption.weight(.semibold))
                .textCase(.uppercase)
                .foregroundStyle(AppTheme.subtle)

            Text(code ?? "------")
                .font(.system(size: 40, weight: .semibold, design: .monospaced))
                .tracking(8)
                .foregroundStyle(AppTheme.primaryText)
                .minimumScaleFactor(0.7)
                .lineLimit(1)
                .accessibilityLabel("Pairing code \((code ?? "").map(String.init).joined(separator: " "))")

            Label(caption, systemImage: "applewatch")
                .font(.caption2)
                .foregroundStyle(AppTheme.subtle)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .lcwCard()
    }
}

struct LCWPairingConnectingView: View {
    let onCancel: () -> Void
    @State private var coordinator = LCWPairingCoordinator.shared

    var body: some View {
        LCWSetupPage(
            stage: .connect,
            title: "Pair with a code",
            subtitle: "Open Listenify on your Apple Watch and keep both apps open."
        ) {
            LCWCodeCard(
                code: coordinator.confirmationCode,
                caption: "This code is sent to your watch. Confirm it there."
            )

            VStack(spacing: AppSpacing.sm) {
                ProgressView()
                Text("Looking for your Apple Watch…")
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
                    .multilineTextAlignment(.center)

                if let message = coordinator.errorMessage {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity)
            .lcwCard()

            Text("This pairing works locally between the two apps. It does not change Apple's own watch pairing.")
                .font(.caption2)
                .foregroundStyle(AppTheme.subtle)
                .fixedSize(horizontal: false, vertical: true)
        } footer: {
            Button("Try Again") { coordinator.startHandshake() }
                .buttonStyle(LCWProminentButtonStyle())
            Button("New Code") { coordinator.refreshPairingCode() }
                .buttonStyle(LCWQuietButtonStyle())
            Button("Cancel", action: onCancel)
                .buttonStyle(LCWQuietButtonStyle())
        }
    }
}

struct LCWDeviceConfirmationView: View {
    let onCancel: () -> Void

    @State private var coordinator = LCWPairingCoordinator.shared

    var body: some View {
        LCWSetupPage(
            stage: .confirm,
            title: "Pairing code",
            subtitle: "Type this code in Listenify on your Apple Watch."
        ) {
            LCWCodeCard(
                code: coordinator.confirmationCode,
                caption: "Listenify on the watch asks for this code."
            )

            if let device = coordinator.discoveredDevice {
                VStack(spacing: AppSpacing.xs) {
                    LCWInfoRow(title: "Device", value: device.deviceName)
                    LCWInfoRow(title: "Software", value: device.systemVersion.isEmpty ? "Not reported" : "watchOS \(device.systemVersion)")
                    LCWInfoRow(title: "Listenify", value: device.appVersion.isEmpty ? "Not reported" : device.appVersion)
                    LCWInfoRow(title: "Compatibility", value: coordinator.watchCapabilities == nil ? "Checking" : "Compatible")
                }
                .lcwCard()
            }

            HStack(spacing: AppSpacing.xs) {
                ProgressView()
                Text("Waiting for the code…")
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
            }
            .frame(maxWidth: .infinity)
            .lcwCard()

            Text("On the watch: open Listenify, tap Enter Pairing Code, then type the six digits. This iPhone then sends your playlists, settings and music over Wi-Fi.")
                .font(.caption2)
                .foregroundStyle(AppTheme.subtle)
                .fixedSize(horizontal: false, vertical: true)

            if let message = coordinator.errorMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } footer: {
            Button("New Code") { coordinator.refreshPairingCode() }
                .buttonStyle(LCWProminentButtonStyle())
            Button("Cancel", action: onCancel)
                .buttonStyle(LCWQuietButtonStyle())
        }
    }
}

/// Builds the manifest input for the setup screens and the management screen.
@MainActor
enum LCWAppleWatchInputBuilder {
    static func make(library: Library, coordinator: LCWPairingCoordinator) async -> LCWMusicSyncCoordinator.Input {
        var lyricsIDs = Set<String>()
        let candidates = Set(library.likedIds).union(coordinator.selectedTrackIDs)
        for song in library.allLibrarySongs where candidates.contains(song.videoId) {
            if await LyricsCache.shared.get(videoId: song.videoId) != nil {
                lyricsIDs.insert(song.videoId)
            }
        }
        return LCWMusicSyncCoordinator.Input(
            songs: library.allLibrarySongs,
            playlists: library.playlists,
            likedIDs: library.likedIds,
            downloads: library.downloads,
            localFileURL: { song in library.offline(song.videoId)?.url },
            lyricsAvailable: { song in lyricsIDs.contains(song.videoId) },
            revision: Int64(Date().timeIntervalSince1970)
        )
    }
}
