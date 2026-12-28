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
                    LCWWelcomeView(onStart: {
                        coordinator.setAccountID(accountID)
                        coordinator.beginSetup()
                    }, onNotNow: { dismiss() })
                case .checkingSystemPairing, .watchNotPaired, .watchAppNotInstalled, .waitingForWatch:
                    LCWDeviceDiscoveryView(onContinue: { dismiss() })
                case .handshakeStarted:
                    LCWPairingConnectingView(onCancel: { dismiss() })
                case .awaitingConfirmation:
                    LCWDeviceConfirmationView(accountID: accountID, onApprove: {
                        coordinator.authorizeAccount(accountID: accountID)
                    }, onCancel: {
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
            coordinator.resumeSetup()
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
        connectivity.activation == .active
            && connectivity.isWatchPaired
            && connectivity.isWatchAppInstalled
    }

    var body: some View {
        LCWSetupPage(
            stage: .connect,
            title: isReady ? "Watch found" : "Find your Apple Watch",
            subtitle: isReady
                ? "Listenify and the watch are ready to connect."
                : "Pair your watch in Apple's Watch app, then install Listenify on it."
        ) {
            statusCard

            if connectivity.isWatchPaired && !connectivity.isWatchAppInstalled {
                LCWInstallationView()
            }

            Text("Listenify cannot install the watch app for you. iOS decides when a watch app is installed.")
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
                checkRow("Listenify installed", isOn: connectivity.isWatchAppInstalled)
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
            if !connectivity.isWatchAppInstalled {
                return "Install Listenify on the Apple Watch from the Watch app."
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

struct LCWPairingConnectingView: View {
    let onCancel: () -> Void
    @State private var coordinator = LCWPairingCoordinator.shared

    var body: some View {
        LCWSetupPage(
            stage: .connect,
            title: "Connecting",
            subtitle: "Open Listenify on your Apple Watch and keep both apps open."
        ) {
            LCWGlowSymbol(symbol: "dot.radiowaves.left.and.right", size: 84)

            VStack(spacing: AppSpacing.sm) {
                ProgressView()
                Text("Waiting for the Apple Watch to answer.")
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
                    .multilineTextAlignment(.center)

                if let message = coordinator.errorMessage {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: .infinity)
            .lcwCard()
        } footer: {
            Button("Try Again") { coordinator.startHandshake() }
                .buttonStyle(LCWProminentButtonStyle())
            Button("Cancel", action: onCancel)
                .buttonStyle(LCWQuietButtonStyle())
        }
    }
}

struct LCWDeviceConfirmationView: View {
    let accountID: String?
    let onApprove: () -> Void
    let onCancel: () -> Void

    @State private var coordinator = LCWPairingCoordinator.shared

    var body: some View {
        LCWSetupPage(
            stage: .confirm,
            title: "Confirm your watch",
            subtitle: "Check that the code on the watch matches this code."
        ) {
            codeCard

            if let device = coordinator.discoveredDevice {
                VStack(spacing: AppSpacing.xs) {
                    LCWInfoRow(title: "Device", value: device.deviceName)
                    LCWInfoRow(title: "Software", value: "watchOS \(device.systemVersion)")
                    LCWInfoRow(title: "Listenify", value: device.appVersion.isEmpty ? "Unknown" : device.appVersion)
                    LCWInfoRow(title: "Compatibility", value: coordinator.watchCapabilities == nil ? "Checking" : "Compatible")
                }
                .lcwCard()
            } else {
                HStack(spacing: AppSpacing.xs) {
                    ProgressView()
                    Text("Reading Apple Watch…")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                }
                .frame(maxWidth: .infinity)
                .lcwCard()
            }

            if let message = coordinator.errorMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
            }
        } footer: {
            Button(action: onApprove) {
                Label("Connect Apple Watch", systemImage: "checkmark.circle.fill")
            }
            .buttonStyle(LCWProminentButtonStyle())

            Button("Resend Code") { coordinator.sendConfirmationCode() }
                .buttonStyle(LCWQuietButtonStyle())
            Button("Cancel", action: onCancel)
                .buttonStyle(LCWQuietButtonStyle())
        }
    }

    private var codeCard: some View {
        VStack(spacing: AppSpacing.xs) {
            Text("Confirmation code")
                .font(.caption.weight(.semibold))
                .textCase(.uppercase)
                .foregroundStyle(AppTheme.subtle)

            Text(coordinator.confirmationCode ?? "------")
                .font(.system(size: 36, weight: .semibold, design: .monospaced))
                .tracking(8)
                .foregroundStyle(AppTheme.primaryText)
                .minimumScaleFactor(0.7)
                .lineLimit(1)

            Label("The same code is shown on the watch", systemImage: "applewatch")
                .font(.caption2)
                .foregroundStyle(AppTheme.subtle)
        }
        .frame(maxWidth: .infinity)
        .lcwCard()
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
