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
        ScrollView {
            VStack(spacing: AppSpacing.lg) {
                LCWStepHeader(step: 10, total: 11, title: "Preparing Your Music", subtitle: "Listenify checks your selection before anything is sent.")

                VStack(spacing: AppSpacing.sm) {
                    if isWorking {
                        ProgressView()
                        Text(step)
                            .font(.caption)
                            .foregroundStyle(AppTheme.subtle)
                    } else if let summaryLine {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(AppTheme.accent)
                        Text(summaryLine)
                            .font(.caption)
                            .multilineTextAlignment(.center)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 120)

                if !isWorking {
                    Button {
                        if let input { onPrepared(input) }
                    } label: {
                        Text("Start Sync").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }

                Text("Preparation reads your library and the watch's reported storage. It never asks watchOS for a time estimate it cannot give.")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.subtle)
                    .multilineTextAlignment(.center)
            }
            .padding(AppSpacing.md)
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
        ScrollView {
            VStack(spacing: AppSpacing.lg) {
                LCWStepHeader(step: 11, total: 11, title: "Syncing Apple Watch", subtitle: "Keep the watch near this iPhone.")

                HStack(spacing: AppSpacing.lg) {
                    Image(systemName: "iphone")
                        .font(.system(size: 40))
                        .foregroundStyle(AppTheme.subtle)
                    Image(systemName: "arrow.right")
                        .foregroundStyle(AppTheme.textAccent)
                    Image(systemName: "applewatch")
                        .font(.system(size: 44))
                        .foregroundStyle(AppTheme.textAccent)
                }

                if let job = coordinator.syncJob, job.expectedBytes > 0 {
                    VStack(spacing: AppSpacing.xs) {
                        ProgressView(value: job.progress)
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

                if let watch = registry.watch {
                    VStack(spacing: 4) {
                        LCWInfoRow(title: "Registrations", value: watch.pairingState.title)
                        LCWInfoRow(title: "Items Verified", value: "\(watch.syncedItemCount)")
                        LCWInfoRow(title: "Pending", value: "\(watch.pendingItemCount)")
                        LCWInfoRow(title: "Failed", value: "\(watch.failedItemCount)")
                    }
                    .padding(AppSpacing.sm)
                    .background(AppTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }

                Text("Pairing is complete once authorization and registration succeed. Music sync continues in the background and may finish later.")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.subtle)
                    .multilineTextAlignment(.center)

                VStack(spacing: AppSpacing.xs) {
                    Button("Continue in Background", action: onContinueInBackground)
                        .buttonStyle(.borderedProminent)
                    Button("Retry Failed Items") { coordinator.retrySync() }
                        .buttonStyle(.bordered)
                        .disabled((registry.watch?.failedItemCount ?? 0) == 0)
                    Button("Close", action: onCancel)
                        .buttonStyle(.plain)
                        .foregroundStyle(AppTheme.subtle)
                }
            }
            .padding(AppSpacing.md)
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
        ScrollView {
            VStack(spacing: AppSpacing.lg) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 54))
                    .foregroundStyle(AppTheme.accent)

                LCWStepHeader(step: 11, total: 11, title: "You're Ready to Listen", subtitle: "Your Apple Watch is now connected to Listenify.")

                if let watch = registry.watch {
                    VStack(spacing: 4) {
                        LCWInfoRow(title: "Apple Watch", value: watch.device.deviceName)
                        LCWInfoRow(title: "Playback Mode", value: watch.playbackMode.title)
                        LCWInfoRow(title: "Library Sync", value: "\(watch.syncedItemCount) Items")
                        LCWInfoRow(title: "Offline Audio", value: watch.storage.map { LCWFormatters.bytes($0.audioBytes) } ?? "Not reported yet")
                        LCWInfoRow(title: "Automatic Sync", value: watch.preferences.automatic.automaticEnabled ? "On" : "Off")
                        LCWInfoRow(title: "Pending Transfers", value: "\(watch.pendingItemCount)")
                    }
                    .padding(AppSpacing.sm)
                    .background(AppTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                    if watch.pendingItemCount > 0 {
                        Text("Pairing is complete. \(watch.pendingItemCount) item(s) are still transferring and continue in the background.")
                            .font(.caption)
                            .foregroundStyle(AppTheme.subtle)
                            .multilineTextAlignment(.center)
                    }
                }

                Button(action: onDone) {
                    Text("Done").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(AppSpacing.md)
        }
        .task {
            coordinator.setAccountID(accountID)
        }
    }
}

// MARK: - Error

struct LCWSetupErrorView: View {
    let onRetry: () -> Void
    let onClose: () -> Void

    @State private var coordinator = LCWPairingCoordinator.shared

    var body: some View {
        ScrollView {
            VStack(spacing: AppSpacing.lg) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 42))
                    .foregroundStyle(.orange)

                LCWStepHeader(
                    step: coordinator.state.setupStep ?? 1,
                    total: 11,
                    title: coordinator.state.title,
                    subtitle: coordinator.errorMessage ?? reason
                )

                VStack(alignment: .leading, spacing: AppSpacing.xs) {
                    Text("What you can do").font(.caption.weight(.semibold))
                    Text("• Keep the watch and iPhone close, with both Listenify apps open.\n• Check that the watch is paired in Apple's Watch app.\n• Make sure you are signed in to Listenify on this iPhone.\n• If the watch was reset, set it up again — your library stays on your account.")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(AppSpacing.sm)
                .background(AppTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                if coordinator.state == .disconnected || coordinator.isPaired {
                    Text("Your Apple Watch stays paired. A temporary disconnection never removes it.")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.subtle)
                        .multilineTextAlignment(.center)
                }

                VStack(spacing: AppSpacing.xs) {
                    Button("Retry", action: onRetry)
                        .buttonStyle(.borderedProminent)
                    Button("Close", action: onClose)
                        .buttonStyle(.plain)
                        .foregroundStyle(AppTheme.subtle)
                }
            }
            .padding(AppSpacing.md)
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
