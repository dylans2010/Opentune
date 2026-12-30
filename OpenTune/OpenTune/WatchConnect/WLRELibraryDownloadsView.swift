import SwiftUI

/// "Library Downloads" inside Listenify Connect's paired Apple Watch
/// management screen. Every number comes from the persisted replication
/// ledger; nothing here animates progress that did not happen.
struct WLREDownloadsSection: View {
    @State private var coordinator = WLRECoordinator.shared
    @Binding var showStorage: Bool
    @State private var showDetails = false
    @State private var confirmRemove = false

    var body: some View {
        Section {
            Toggle(isOn: Binding(
                get: { coordinator.automaticDownloadEnabled },
                set: { coordinator.setAutomaticDownloadEnabled($0) }
            )) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Automatic Download Library")
                        .font(.body)
                    Text("Automatically download your entire music library to your Apple Watch, even when its screen is off, so you can listen without your iPhone.")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                }
            }
            .disabled(!coordinator.isWatchPaired)

            statusBlock
            progressBlock
            accountingBlock
        } header: {
            Text("Library Downloads")
        } footer: {
            Text("Listenify hands downloads to watchOS, which delivers them in the background when the Apple Watch is charging, near this iPhone, and has free space. Large libraries can take a long time; Listenify keeps working until the watch confirms every downloadable song.")
        }

        Section {
            Button {
                coordinator.downloadNow()
            } label: {
                Label("Download Now", systemImage: "arrow.down.circle")
            }
            .disabled(!coordinator.isConfigured)

            if coordinator.isPaused {
                Button {
                    coordinator.resumeDownloads()
                } label: {
                    Label("Resume Downloads", systemImage: "play.circle")
                }
                .disabled(!coordinator.isConfigured)
            } else {
                Button {
                    coordinator.pauseDownloads()
                } label: {
                    Label("Pause Downloads", systemImage: "pause.circle")
                }
                .disabled(!coordinator.isConfigured)
            }

            Button {
                showStorage = true
            } label: {
                Label("Manage Storage", systemImage: "internaldrive")
            }

            Button {
                showDetails = true
            } label: {
                Label("View Download Details", systemImage: "list.bullet.rectangle")
            }

            Button {
                coordinator.retryFailedDownloads()
            } label: {
                Label("Retry Failed Downloads", systemImage: "arrow.clockwise")
            }
            .disabled(coordinator.progress.ledger.eligibleAssets == 0)

            Button {
                coordinator.verifyDownloadedLibrary()
            } label: {
                Label("Verify Downloaded Library", systemImage: "checkmark.shield")
            }
            .disabled(coordinator.progress.ledger.verifiedOfflineAssets == 0)

            Button(role: .destructive) {
                confirmRemove = true
            } label: {
                Label("Remove Downloaded Music", systemImage: "trash")
            }
            .disabled(coordinator.progress.ledger.verifiedOfflineAssets == 0)

            #if DEBUG
            NavigationLink {
                WLREDiagnosticsView()
            } label: {
                Label("Replication Diagnostics", systemImage: "waveform.path.ecg")
            }
            #endif
        }
        .confirmationDialog("Remove Downloaded Music from Apple Watch?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove Downloaded Music", role: .destructive) {
                coordinator.removeDownloadedMusic()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes only the music downloaded to this Apple Watch. Your iPhone library and Listenify settings stay intact. Downloading stops until your library changes or you tap Download Now.")
        }
        .sheet(isPresented: $showDetails) {
            NavigationStack { WLREDownloadDetailsView() }
        }
    }

    private var statusBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: AppSpacing.xs) {
                Text(coordinator.statusHeadline)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if coordinator.isReconciling || coordinator.progress.reconciliationRunning {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            if coordinator.isWatchPaired {
                Text(coordinator.health.level.title + (coordinator.health.reasons.first.map { " · \($0)" } ?? ""))
                    .font(.caption2)
                    .foregroundStyle(AppTheme.subtle)
            }
            if let error = coordinator.progress.lastError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var progressBlock: some View {
        let snapshot = coordinator.progress
        let working = coordinator.isReconciling || snapshot.reconciliationRunning
        stageRow("Library discovery", fraction: snapshot.discoveryFraction, active: working)
        stageRow("Audio preparation", fraction: snapshot.preparationFraction, active: working && snapshot.ledger.awaitingPreparation > 0)
        stageRow("Audio transfer", fraction: snapshot.transferFraction, active: working && snapshot.ledger.awaitingTransport > 0)
        stageRow("Watch verification", fraction: snapshot.verificationFraction, active: working && snapshot.ledger.awaitingVerification > 0)
        stageRow("Final library reconciliation", fraction: snapshot.reconciliationFraction, active: working && snapshot.expectedPages > 0)
    }

    @ViewBuilder
    private func stageRow(_ title: String, fraction: Double?, active: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title)
                    .font(.caption)
                Spacer()
                Text(fraction.map { "\(Int(($0 * 100).rounded()))%" } ?? (active ? "Working" : "—"))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(AppTheme.subtle)
            }
            if let fraction {
                ProgressView(value: fraction)
                    .tint(AppTheme.accent)
            } else if active {
                ProgressView()
                    .controlSize(.mini)
            }
        }
        .padding(.vertical, 1)
    }

    @ViewBuilder
    private var accountingBlock: some View {
        let snapshot = coordinator.progress
        let ledger = snapshot.ledger
        let completion = snapshot.completion
        Group {
            LCWInfoRow(title: "Audio assets in library", value: "\(ledger.totalAssets)")
            LCWInfoRow(title: "Eligible for Apple Watch", value: "\(ledger.eligibleAssets)")
            LCWInfoRow(title: "Verified offline", value: "\(ledger.verifiedOfflineAssets)")
            if ledger.awaitingPreparation > 0 {
                LCWInfoRow(title: "Awaiting preparation", value: "\(ledger.awaitingPreparation)")
            }
            if ledger.awaitingTransport > 0 {
                LCWInfoRow(title: "Awaiting transport", value: "\(ledger.awaitingTransport)")
            }
            if ledger.awaitingVerification > 0 {
                LCWInfoRow(title: "Awaiting watch confirmation", value: "\(ledger.awaitingVerification)")
            }
            if ledger.temporarilyUnavailable > 0 {
                LCWInfoRow(title: "Temporarily unavailable", value: "\(ledger.temporarilyUnavailable)")
            }
            if ledger.restrictedAssets > 0 {
                LCWInfoRow(title: "Restricted or unsupported", value: "\(ledger.restrictedAssets)")
            }
            if completion.storageBlockedCount > 0 {
                LCWInfoRow(title: "Waiting for watch storage", value: "\(completion.storageBlockedCount)")
            }
            LCWInfoRow(title: "Downloaded to watch", value: LCWFormatters.bytes(ledger.downloadedBytes))
            LCWInfoRow(title: "Remaining eligible", value: LCWFormatters.bytes(ledger.remainingEligibleBytes))
            LCWInfoRow(title: "Watch storage", value: snapshot.watchStorage?.state.title ?? "Not reported yet")
            LCWInfoRow(title: "Library revision", value: "\(snapshot.libraryRevision)")
            if snapshot.expectedPages > 0 {
                LCWInfoRow(title: "Manifest pages", value: "\(snapshot.receivedPages) of \(snapshot.expectedPages)")
            }
            LCWInfoRow(title: "Last successful replication", value: LCWFormatters.relative(snapshot.lastSuccessfulReplication))
        }
    }
}

// MARK: - Manage Storage

struct WLREStorageManagementView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var coordinator = WLRECoordinator.shared
    @State private var confirmRemove = false

    var body: some View {
        List {
            Section("Apple Watch Storage") {
                if let report = coordinator.progress.watchStorage {
                    LCWInfoRow(title: "Capacity", value: report.state.title)
                    LCWInfoRow(title: "Total capacity", value: report.totalBytes.map(LCWFormatters.bytes) ?? "Unknown")
                    LCWInfoRow(title: "Downloaded audio", value: LCWFormatters.bytes(report.permanentAudioBytes))
                    LCWInfoRow(title: "Artwork", value: LCWFormatters.bytes(report.artworkBytes))
                    LCWInfoRow(title: "Lyrics", value: LCWFormatters.bytes(report.lyricsBytes))
                    LCWInfoRow(title: "Library database", value: LCWFormatters.bytes(report.databaseBytes))
                    LCWInfoRow(title: "Temporary staging", value: LCWFormatters.bytes(report.stagingBytes))
                    LCWInfoRow(title: "Reserved for incoming", value: LCWFormatters.bytes(report.reservedBytes))
                    LCWInfoRow(title: "Safety reserve", value: LCWFormatters.bytes(report.safetyReserveBytes))
                    if let usable = report.usableBytesForNewAudio() {
                        LCWInfoRow(title: "Usable for new audio", value: LCWFormatters.bytes(usable))
                    }
                    LCWInfoRow(title: "Measured", value: LCWFormatters.relative(report.measuredAt))
                } else {
                    Text("The Apple Watch has not reported its storage yet. Unknown capacity is never treated as zero; the engine asks for a fresh reading and keeps metadata intact.")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                }
                Button {
                    coordinator.refreshWatchInventory()
                } label: {
                    Label("Refresh Watch Storage and Inventory", systemImage: "arrow.clockwise")
                }
            }

            Section("Library Demand") {
                let ledger = coordinator.progress.ledger
                LCWInfoRow(title: "Eligible audio on the watch", value: "\(ledger.verifiedOfflineAssets) of \(ledger.eligibleAssets)")
                LCWInfoRow(title: "Downloaded audio bytes", value: LCWFormatters.bytes(ledger.downloadedBytes))
                LCWInfoRow(title: "Remaining eligible bytes", value: LCWFormatters.bytes(ledger.remainingEligibleBytes))
                if coordinator.progress.completion.storageBlockedCount > 0 {
                    LCWInfoRow(title: "Songs waiting for space", value: "\(coordinator.progress.completion.storageBlockedCount)")
                }
                Text("If the Apple Watch cannot hold the whole library, every song that fits is downloaded, the rest stay in the desired library, and downloading resumes automatically when space is free.")
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
            }

            Section {
                Button(role: .destructive) {
                    confirmRemove = true
                } label: {
                    Label("Remove Downloaded Music", systemImage: "trash")
                }
                .disabled(coordinator.progress.ledger.verifiedOfflineAssets == 0)
            } footer: {
                Text("Removes only this Apple Watch's downloaded audio. Your iPhone library, playlists and Automatic Download Library setting stay intact.")
            }
        }
        .navigationTitle("Watch Library Storage")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
        .confirmationDialog("Remove Downloaded Music from Apple Watch?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove Downloaded Music", role: .destructive) {
                coordinator.removeDownloadedMusic()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes only the music downloaded to this Apple Watch.")
        }
    }
}

// MARK: - Download details

struct WLREDownloadDetailsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var coordinator = WLRECoordinator.shared
    @State private var problems: [WLREProblemTrack] = []

    var body: some View {
        List {
            Section("Summary") {
                let snapshot = coordinator.progress
                LCWInfoRow(title: "Status", value: coordinator.statusHeadline)
                LCWInfoRow(title: "Verified offline", value: "\(snapshot.ledger.verifiedOfflineAssets) of \(snapshot.ledger.eligibleAssets) eligible")
                LCWInfoRow(title: "Revision", value: "\(snapshot.libraryRevision)")
                LCWInfoRow(title: "Manifest", value: snapshot.manifestID?.uuidString.prefix(8).description ?? "Not built yet")
                LCWInfoRow(title: "Reconciliation", value: snapshot.sessionState.rawValue)
            }
            if coordinator.health.reasons.isEmpty == false {
                Section("Health") {
                    ForEach(coordinator.health.reasons, id: \.self) { reason in
                        Text(reason).font(.caption)
                    }
                }
            }
            Section {
                if problems.isEmpty {
                    Text("No song is waiting. Every eligible song is confirmed offline on the Apple Watch.")
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                } else {
                    ForEach(problems) { track in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title.isEmpty ? track.trackID : track.title)
                                .font(.subheadline)
                            if !track.artist.isEmpty {
                                Text(track.artist)
                                    .font(.caption2)
                                    .foregroundStyle(AppTheme.subtle)
                            }
                            Text(track.summary)
                                .font(.caption)
                                .foregroundStyle(track.isEligible ? .secondary : .orange)
                        }
                    }
                }
            } header: {
                Text("Songs Not Yet Offline")
            } footer: {
                Text("This list shows up to 500 songs. Songs being prepared for the first time are not listed until their source is resolved. Restricted songs can never be stored offline; every other eligible song stays in the library until the watch confirms it.")
            }
        }
        .navigationTitle("Download Details")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
        .onAppear { problems = coordinator.problemTracks(limit: 500) }
    }
}

// MARK: - Debug diagnostics

#if DEBUG
struct WLREDiagnosticsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var coordinator = WLRECoordinator.shared
    @State private var snapshot = WLREDiagnosticsSnapshot()
    @State private var confirmAction: WLREConfirmAction?
    @State private var refreshTimer: Timer?

    enum WLREConfirmAction: String, Identifiable {
        case removeMusic
        case simulateLostAck
        case simulateCorrupted

        var id: String { rawValue }

        var title: String {
            switch self {
            case .removeMusic: return "Remove Downloaded Music?"
            case .simulateLostAck: return "Simulate Lost Acknowledgements?"
            case .simulateCorrupted: return "Simulate Corrupted Asset?"
            }
        }

        var message: String {
            switch self {
            case .removeMusic: return "Deletes the audio downloaded to this Apple Watch. The iPhone library stays intact."
            case .simulateLostAck: return "Marks confirmed assets as unconfirmed locally. The next inventory reconciliation must repair the ledger without resending audio."
            case .simulateCorrupted: return "Asks the watch to re-verify every installed file; a corrupted file is rejected and repaired."
            }
        }
    }

    var body: some View {
        List {
            Section("Session") {
                LCWInfoRow(title: "Account scope", value: snapshot.accountScope ?? "—")
                LCWInfoRow(title: "Target watch", value: snapshot.deviceIdentity ?? "—")
                LCWInfoRow(title: "Session state", value: snapshot.sessionState)
                LCWInfoRow(title: "Activation", value: snapshot.sessionActivation)
                LCWInfoRow(title: "Immediately reachable", value: snapshot.reachable ? "Yes" : "No")
                LCWInfoRow(title: "Pending content", value: snapshot.hasContentPending ? "Yes" : "No")
                LCWInfoRow(title: "Outstanding files", value: "\(snapshot.outstandingFileTransfers)")
                LCWInfoRow(title: "Outstanding user info", value: "\(snapshot.outstandingUserInfoTransfers)")
                LCWInfoRow(title: "Last background opportunity", value: LCWFormatters.relative(snapshot.lastBackgroundOpportunity))
            }
            Section("Manifest and ledger") {
                LCWInfoRow(title: "Manifest", value: snapshot.manifestID ?? "—")
                LCWInfoRow(title: "Library revision", value: "\(snapshot.libraryRevision)")
                LCWInfoRow(title: "Pages", value: "\(snapshot.receivedManifestPages) of \(snapshot.expectedManifestPages)")
                LCWInfoRow(title: "Prepared assets", value: "\(snapshot.preparedAssets)")
                LCWInfoRow(title: "Submitted assets", value: "\(snapshot.submittedAssets)")
                LCWInfoRow(title: "Durably received", value: "\(snapshot.durablyReceivedAssets)")
                LCWInfoRow(title: "Verified assets", value: "\(snapshot.verifiedAssets)")
                LCWInfoRow(title: "Installed assets", value: "\(snapshot.installedAssets)")
                LCWInfoRow(title: "Receipts recorded", value: "\(snapshot.pendingReceipts)")
                LCWInfoRow(title: "Storage reservations", value: "\(snapshot.storageReservations) · \(LCWFormatters.bytes(snapshot.reservedBytes))")
                LCWInfoRow(title: "Watch storage", value: snapshot.watchStorage)
                LCWInfoRow(title: "Completion", value: "\(snapshot.completionHeadline) (\(snapshot.completionStatus))")
                LCWInfoRow(title: "Recovery operations", value: "\(snapshot.recoveryOperationCount)")
                if !snapshot.recentFailureCategories.isEmpty {
                    LCWInfoRow(title: "Recent failures", value: snapshot.recentFailureCategories.joined(separator: ", "))
                }
            }
            Section("Actions") {
                Button("Reconcile Now") { coordinator.debugReconcileNow() }
                Button("Refresh Inventory") { coordinator.refreshWatchInventory() }
                Button("Verify Local Assets") { coordinator.verifyDownloadedLibrary() }
                Button("Retry Recoverable Failures") { coordinator.retryFailedDownloads() }
                ShareLink(item: snapshot.exportedText()) {
                    Label("Export Diagnostic Report", systemImage: "square.and.arrow.up")
                }
            }
            Section("Simulation") {
                Button("Simulate Transport Interruption") { coordinator.debugSimulateTransportInterruption() }
                Button("Simulate Unknown Storage") { coordinator.debugSimulateUnknownStorage() }
                Button("Simulate Lost Acknowledgement") { confirmAction = .simulateLostAck }
                Button("Simulate Corrupted Asset") { confirmAction = .simulateCorrupted }
            }
            Section("Destructive") {
                Button("Remove Downloaded Music", role: .destructive) { confirmAction = .removeMusic }
            }
            Section("Recent Events") {
                if snapshot.recentEvents.isEmpty {
                    Text("No events recorded yet.").font(.caption).foregroundStyle(AppTheme.subtle)
                } else {
                    ForEach(snapshot.recentEvents, id: \.id) { event in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(event.name).font(.caption.monospaced())
                            Text(eventSubtitle(event)).font(.caption2).foregroundStyle(AppTheme.subtle)
                        }
                    }
                }
            }
        }
        .navigationTitle("Replication Diagnostics")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") {
                    refreshTimer?.invalidate()
                    dismiss()
                }
            }
        }
        .onAppear {
            refresh()
            refreshTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
                Task { @MainActor in refresh() }
            }
        }
        .onDisappear {
            refreshTimer?.invalidate()
            refreshTimer = nil
        }
        .confirmationDialog(confirmAction?.title ?? "", isPresented: Binding(
            get: { confirmAction != nil },
            set: { if !$0 { confirmAction = nil } }
        ), titleVisibility: .visible) {
            if let action = confirmAction {
                Button(action.title, role: .destructive) {
                    switch action {
                    case .removeMusic: coordinator.removeDownloadedMusic()
                    case .simulateLostAck: coordinator.debugSimulateLostAcknowledgement()
                    case .simulateCorrupted: coordinator.debugSimulateCorruptedAsset()
                    }
                    confirmAction = nil
                }
                Button("Cancel", role: .cancel) { confirmAction = nil }
            }
        } message: {
            Text(confirmAction?.message ?? "")
        }
    }

    private func refresh() {
        snapshot = coordinator.diagnosticsSnapshot()
    }

    private func eventSubtitle(_ event: WLREJournalEvent) -> String {
        var parts: [String] = []
        parts.append(LCWFormatters.relative(event.timestamp))
        if let assetID = event.assetID { parts.append(String(assetID.prefix(10))) }
        if let text = event.text, !text.isEmpty { parts.append(text) }
        if let number = event.number { parts.append(String(format: "%.0f", number)) }
        return parts.joined(separator: " · ")
    }
}
#endif
