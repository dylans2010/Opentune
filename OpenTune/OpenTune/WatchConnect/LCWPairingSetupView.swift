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
                    Button("Close") {
                        if coordinator.state.needsSetup {
                            coordinator.cancelSetup()
                        }
                        dismiss()
                    }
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
        ScrollView {
            VStack(spacing: AppSpacing.lg) {
                ZStack {
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .fill(AppTheme.accent.opacity(0.16))
                        .frame(height: 150)
                    HStack(spacing: AppSpacing.lg) {
                        Image(systemName: "iphone")
                            .font(.system(size: 44))
                            .foregroundStyle(AppTheme.subtle)
                        Image(systemName: "applewatch")
                            .font(.system(size: 52))
                            .foregroundStyle(AppTheme.textAccent)
                        Image(systemName: "music.note")
                            .font(.system(size: 30))
                            .foregroundStyle(AppTheme.textAccent)
                    }
                }

                LCWStepHeader(step: 1, total: 11, title: "Listenify on Apple Watch", subtitle: "Your music. Your wrist. Wherever you go.")

                VStack(alignment: .leading, spacing: AppSpacing.sm) {
                    benefit("play.circle", "Control music playing on your iPhone")
                    benefit("square.stack", "Browse your library, playlists and favorites")
                    benefit("quote.bubble", "View synchronized lyrics")
                    benefit("wand.and.stars", "Use DJ and Smart Shuffle")
                    benefit("arrow.down.circle", "Sync eligible music for listening without your iPhone")
                    benefit("appletvremote.gen4", "Manage your listening devices")
                }

                Text("Independent playback is offered only when the content may legally live on the watch. Otherwise the watch plays through your iPhone.")
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)

                VStack(spacing: AppSpacing.xs) {
                    Button(action: onStart) {
                        Text("Get Started").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    Button("Not Now", action: onNotNow)
                        .buttonStyle(.plain)
                        .foregroundStyle(AppTheme.subtle)
                }
            }
            .padding(AppSpacing.md)
        }
    }

    private func benefit(_ symbol: String, _ text: String) -> some View {
        Label {
            Text(text).font(.subheadline)
        } icon: {
            Image(systemName: symbol).foregroundStyle(AppTheme.textAccent)
        }
    }
}

// MARK: - Discovery

struct LCWDeviceDiscoveryView: View {
    let onContinue: () -> Void

    @State private var coordinator = LCWPairingCoordinator.shared
    @State private var connectivity = LCWConnectivityManager.shared

    var body: some View {
        ScrollView {
            VStack(spacing: AppSpacing.lg) {
                LCWStepHeader(step: 1, total: 11, title: "Find Your Apple Watch", subtitle: "Make sure your Apple Watch is paired with this iPhone.")

                statusCard

                if connectivity.isWatchPaired && !connectivity.isWatchAppInstalled {
                    LCWInstallationView()
                }

                VStack(spacing: AppSpacing.xs) {
                    Button("Check Again") {
                        coordinator.refreshSystemPairing()
                    }
                    .buttonStyle(.bordered)
                    Button("Continue") { onContinue() }
                        .buttonStyle(.plain)
                        .foregroundStyle(AppTheme.subtle)
                }
            }
            .padding(AppSpacing.md)
        }
        .task { coordinator.refreshSystemPairing() }
    }

    private var statusCard: some View {
        VStack(spacing: AppSpacing.sm) {
            HStack(spacing: AppSpacing.md) {
                if connectivity.activation == .active && connectivity.isWatchPaired && connectivity.isWatchAppInstalled {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(AppTheme.accent)
                } else if connectivity.activation == .unknown || connectivity.activation == .notActivated {
                    ProgressView()
                } else {
                    Image(systemName: "exclamationmark.circle")
                        .foregroundStyle(.orange)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(connectivity.connectionSummary)
                        .font(.subheadline.weight(.semibold))
                    Text(hint)
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                }
                Spacer()
            }
        }
        .padding(AppSpacing.sm)
        .background(AppTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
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
            Text("Install Listenify on Apple Watch")
                .font(.headline)
            Text("1. Open the Apple Watch app on this iPhone.\n2. Tap Available Apps, then Install next to Listenify.\n3. Keep the watch on its charger until the install finishes.")
                .font(.caption)
                .foregroundStyle(AppTheme.subtle)
            Text("Listenify cannot install the watch app for you; iOS decides when an app is installed.")
                .font(.caption2)
                .foregroundStyle(AppTheme.subtle)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(AppSpacing.sm)
        .background(AppTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

// MARK: - Connecting + confirmation

struct LCWPairingConnectingView: View {
    let onCancel: () -> Void
    @State private var coordinator = LCWPairingCoordinator.shared

    var body: some View {
        VStack(spacing: AppSpacing.lg) {
            LCWStepHeader(step: 2, total: 11, title: "Connecting", subtitle: "Open Listenify on your Apple Watch.")
            ProgressView()
            Text("Waiting for the Apple Watch to answer. Keep both apps open.")
                .font(.caption)
                .foregroundStyle(AppTheme.subtle)
                .multilineTextAlignment(.center)
            if let message = coordinator.errorMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
            }
            Spacer()
            VStack(spacing: AppSpacing.xs) {
                Button("Try Again") { coordinator.startHandshake() }
                    .buttonStyle(.bordered)
                Button("Cancel", action: onCancel)
                    .buttonStyle(.plain)
                    .foregroundStyle(AppTheme.subtle)
            }
        }
        .padding(AppSpacing.md)
    }
}

struct LCWDeviceConfirmationView: View {
    let accountID: String?
    let onApprove: () -> Void
    let onCancel: () -> Void

    @State private var coordinator = LCWPairingCoordinator.shared

    var body: some View {
        ScrollView {
            VStack(spacing: AppSpacing.lg) {
                LCWStepHeader(step: 3, total: 11, title: "Connect Your Apple Watch", subtitle: "Confirm the code on both devices.")

                if let device = coordinator.discoveredDevice {
                    VStack(spacing: 4) {
                        LCWInfoRow(title: "Device", value: device.deviceName)
                        LCWInfoRow(title: "Software", value: "watchOS \(device.systemVersion)")
                        LCWInfoRow(title: "Listenify", value: device.appVersion.isEmpty ? "Unknown" : device.appVersion)
                        LCWInfoRow(title: "Compatibility", value: coordinator.watchCapabilities == nil ? "Checking" : "Compatible")
                    }
                    .padding(AppSpacing.sm)
                    .background(AppTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                } else {
                    HStack {
                        ProgressView()
                        Text("Reading Apple Watch…")
                            .font(.caption)
                            .foregroundStyle(AppTheme.subtle)
                    }
                }

                VStack(spacing: AppSpacing.xs) {
                    Text("Confirmation C    ode")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                    Text(coordinator.confirmationCode ?? "------")
                        .font(.system(size: 34, weight: .semibold, design: .monospaced))
                        .tracking(6)
                    Text("The same code is shown on the watch. If it differs, stop this now.")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.subtle)
                        .multilineTextAlignment(.center)
                }

                if let message = coordinator.errorMessage {
                    Text(message).font(.caption).foregroundStyle(.orange).multilineTextAlignment(.center)
                }

                VStack(spacing: AppSpacing.xs) {
                    Button(action: onApprove) {
                        Text("Connect Apple Watch").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    Button("Resend Code") { coordinator.sendConfirmationCode() }
                        .buttonStyle(.bordered)
                    Button("Cancel", action: onCancel)
                        .buttonStyle(.plain)
                        .foregroundStyle(AppTheme.subtle)
                }
            }
            .padding(AppSpacing.md)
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
