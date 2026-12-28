import SwiftUI

// MARK: - Preparation

struct LCWSyncPreparationView: View {
    let makeInput: () async -> LCWMusicSyncCoordinator.Input
    let onPrepared: (LCWMusicSyncCoordinator.Input) -> Void

    @State private var step = "Validating Your Selection"
    @State private var isWorking = true
    @State private var input: LCWMusicSyncCoordinator.Input?
    @State private var summaryLine: String?

    var body: some View {
        LCWSetupPage(
            stage: .sync,
            title: "Preparing your music",
            subtitle: "Listenify checks your selection before anything is sent."
        ) {
            VStack(spacing: AppSpacing.sm) {
                if isWorking {
                    ProgressView()
                    Text(step)
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                } else if let summaryLine {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 34))
                        .foregroundStyle(AppTheme.accent)
                    Text(summaryLine)
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 160)
            .lcwCard()

            Text("Preparation reads your library and the watch's reported storage. It never asks watchOS for a time estimate it cannot give.")
                .font(.caption2)
                .foregroundStyle(AppTheme.subtle)
                .fixedSize(horizontal: false, vertical: true)
        } footer: {
            if !isWorking {
                Button {
                    if let input { onPrepared(input) }
                } label: {
                    Label("Start Sync", systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(LCWProminentButtonStyle())
            } else {
                Text("Checking your selection…")
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
                    .frame(height: 52)
            }
        }
        .task {
            isWorking = true
            step = "Reading Library"
            let built = await makeInput()
            input = built
            step = "Building Transfer List"
            try? await Task.sleep(for: .milliseconds(300))
            isWorking = false
            let plan = LCWMusicSyncCoordinator.plan(
                input: built,
                selectedTrackIDs: LCWPairingCoordinator.shared.selectedTrackIDs,
                selectedPlaylistIDs: LCWPairingCoordinator.shared.selectedPlaylistIDs
            )
            summaryLine = "\(plan.metadataCount) songs, \(plan.artworkCount) artwork items and \(plan.lyricsCount) lyrics are ready. Offline audio: \(LCWFormatters.bytes(plan.offlineBytes))."
        }
    }
}

// MARK: - Progress

struct LCWSyncProgressView: View {
    let onContinueInBackground: () -> Void
    let onCancel: () -> Void

    @State private var coordinator = LCWPairingCoordinator.shared
    @State private var registry = LCWDeviceRegistry.shared

    var body: some View {
        LCWSetupPage(
            stage: .sync,
            title: "Syncing Apple Watch",
            subtitle: "Keep the watch near this iPhone."
        ) {
            VStack(spacing: AppSpacing.md) {
                HStack(spacing: AppSpacing.lg) {
                    Image(systemName: "iphone")
                        .font(.system(size: 34))
                        .foregroundStyle(AppTheme.subtle)
                    Image(systemName: "arrow.right")
                        .foregroundStyle(AppTheme.accent)
                    Image(systemName: "applewatch")
                        .font(.system(size: 38))
                        .foregroundStyle(AppTheme.textAccent)
                }

                if let job = coordinator.syncJob, job.expectedBytes > 0 {
                    VStack(spacing: AppSpacing.xs) {
                        ProgressView(value: job.progress)
                            .tint(AppTheme.accent)
                        Text("\(job.completedIDs.count) done · \(job.pendingIDs.count) pending · \(job.failedIDs.count) failed")
                            .font(.caption)
                            .foregroundStyle(AppTheme.subtle)
                        Text("\(LCWFormatters.bytes(job.verifiedBytes)) of \(LCWFormatters.bytes(job.expectedBytes)) verified")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.subtle)
                    }
                } else {
                    VStack(spacing: AppSpacing.xs) {
                        ProgressView()
                        Text(coordinator.syncSummary ?? "Waiting for the Apple Watch to accept the transfer list.")
                            .font(.caption)
                            .foregroundStyle(AppTheme.subtle)
                            .multilineTextAlignment(.center)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .lcwCard()

            if let watch = registry.watch {
                VStack(spacing: AppSpacing.xs) {
                    LCWInfoRow(title: "State", value: watch.pairingState.title)
                    LCWInfoRow(title: "Items verified", value: "\(watch.syncedItemCount)")
                    LCWInfoRow(title: "Pending", value: "\(watch.pendingItemCount)")
                    LCWInfoRow(title: "Failed", value: "\(watch.failedItemCount)")
                }
                .lcwCard()
            }

            Text("Pairing is complete once authorization and registration succeed. Music sync continues in the background and may finish later.")
                .font(.caption2)
                .foregroundStyle(AppTheme.subtle)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        } footer: {
            Button("Continue in Background", action: onContinueInBackground)
                .buttonStyle(LCWProminentButtonStyle())

            Button("Retry Failed Items") { coordinator.retrySync() }
                .buttonStyle(LCWQuietButtonStyle())
                .disabled((registry.watch?.failedItemCount ?? 0) == 0)

            Button("Close", action: onCancel)
                .buttonStyle(LCWQuietButtonStyle())
        }
    }
}

// MARK: - Finished

struct LCWSetupFinishedView: View {
    let accountID: String?
    let onDone: () -> Void

    @State private var registry = LCWDeviceRegistry.shared
    @State private var coordinator = LCWPairingCoordinator.shared

    var body: some View {
        LCWSetupPage(
            stage: .sync,
            title: "You're ready to listen",
            subtitle: "Your Apple Watch is now connected to Listenify."
        ) {
            LCWGlowSymbol(symbol: "applewatch", secondarySymbol: "checkmark", size: 92)

            if let watch = registry.watch {
                VStack(spacing: AppSpacing.xs) {
                    LCWInfoRow(title: "Apple Watch", value: watch.device.deviceName)
                    rowDivider
                    LCWInfoRow(title: "Playback mode", value: watch.playbackMode.title)
                    rowDivider
                    LCWInfoRow(title: "Library sync", value: "\(watch.syncedItemCount) items")
                    rowDivider
                    LCWInfoRow(title: "Offline audio", value: watch.storage.map { LCWFormatters.bytes($0.audioBytes) } ?? "Not reported yet")
                    rowDivider
                    LCWInfoRow(title: "Automatic sync", value: watch.preferences.automatic.automaticEnabled ? "On" : "Off")
                }
                .lcwCard()

                if watch.pendingItemCount > 0 {
                    Text("Pairing is complete. \(watch.pendingItemCount) item(s) are still transferring and continue in the background.")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } footer: {
            Button("Done", action: onDone)
                .buttonStyle(LCWProminentButtonStyle())
        }
        .task {
            coordinator.setAccountID(accountID)
        }
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(AppTheme.subtle.opacity(0.14))
            .frame(height: 0.5)
    }
}

// MARK: - Error

struct LCWSetupErrorView: View {
    let onRetry: () -> Void
    let onClose: () -> Void

    @State private var coordinator = LCWPairingCoordinator.shared

    var body: some View {
        LCWSetupPage(
            stage: LCWSetupStage.from(step: coordinator.state.setupStep ?? 1),
            title: coordinator.state.title,
            subtitle: coordinator.errorMessage ?? reason
        ) {
            LCWGlowSymbol(symbol: "exclamationmark.triangle.fill", size: 80)

            VStack(alignment: .leading, spacing: AppSpacing.sm) {
                Text("What you can do")
                    .font(.subheadline.weight(.semibold))

                VStack(alignment: .leading, spacing: AppSpacing.xs) {
                    tip("Keep the watch and iPhone close, with both Listenify apps open.")
                    tip("Check that the watch is paired in Apple's Watch app.")
                    tip("Make sure you are signed in to Listenify on this iPhone.")
                    tip("If the watch was reset, set it up again — your library stays on your account.")
                }
            }
            .lcwCard()

            if coordinator.state == .disconnected || coordinator.isPaired {
                Text("Your Apple Watch stays paired. A temporary disconnection never removes it.")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.subtle)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
        } footer: {
            Button("Try Again", action: onRetry)
                .buttonStyle(LCWProminentButtonStyle())
            Button("Close", action: onClose)
                .buttonStyle(LCWQuietButtonStyle())
        }
    }

    private func tip(_ text: String) -> some View {
        HStack(alignment: .top, spacing: AppSpacing.xs) {
            Circle()
                .fill(AppTheme.accent.opacity(0.6))
                .frame(width: 5, height: 5)
                .padding(.top, 6)
            Text(text)
                .font(.caption)
                .foregroundStyle(AppTheme.subtle)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var reason: String {
        switch coordinator.state {
        case .authorizationExpired: return "The Apple Watch authorization expired. Connect your account again."
        case .disconnected: return "The Apple Watch is not reachable right now."
        default: return "Listenify could not finish this step."
        }
    }
}
