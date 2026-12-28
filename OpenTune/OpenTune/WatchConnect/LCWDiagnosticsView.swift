#if DEBUG
import SwiftUI

/// Debug-only view of the Apple Watch link. Never shows tokens, codes or
/// account identifiers.
struct LCWDiagnosticsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var integration = LCWIntegrationCenter.shared
    @State private var confirmReset = false

    private var connectivity: LCWConnectivityManager { integration.connectivity }
    private var coordinator: LCWPairingCoordinator { integration.coordinator }

    var body: some View {
        List {
            Section("WatchConnectivity") {
                LCWInfoRow(title: "Activation", value: connectivity.activation.rawValue)
                LCWInfoRow(title: "System paired", value: connectivity.isWatchPaired ? "Yes" : "No")
                LCWInfoRow(title: "Listenify installed", value: connectivity.isWatchAppInstalled ? "Yes" : "No")
                LCWInfoRow(title: "Reachable", value: connectivity.isReachable ? "Yes" : "No")
                LCWInfoRow(title: "Messages", value: "\(connectivity.messageCount) received")
                LCWInfoRow(title: "Last received", value: connectivity.lastReceivedSummary ?? "None")
                LCWInfoRow(title: "Last received at", value: LCWFormatters.relative(connectivity.lastReceivedAt))
                LCWInfoRow(title: "File transfers", value: "\(connectivity.fileTransferCount)")
                LCWInfoRow(title: "Outstanding transfers", value: "\(connectivity.outstandingTransfers.count)")
                if let error = connectivity.lastError {
                    LCWInfoRow(title: "Last error", value: error)
                }
            }

            Section("Pairing") {
                LCWInfoRow(title: "State", value: coordinator.state.rawValue)
                LCWInfoRow(title: "Registered", value: integration.registry.hasRegisteredWatch ? "Yes" : "No")
                LCWInfoRow(title: "Authorization", value: (integration.registry.watch?.isAuthorizationValid ?? false) ? "Valid" : "Not valid")
                LCWInfoRow(title: "Protocol version", value: "\(LCWProtocol.currentVersion)")
                LCWInfoRow(title: "Manifest revision", value: "\(integration.registry.watch?.manifestRevision ?? 0)")
                if let message = coordinator.errorMessage {
                    LCWInfoRow(title: "Last error", value: message)
                }
            }

            Section("Synchronization") {
                if let job = coordinator.syncJob {
                    LCWInfoRow(title: "Job", value: String(job.id.prefix(8)) + "…")
                    LCWInfoRow(title: "Completed", value: "\(job.completedIDs.count)")
                    LCWInfoRow(title: "Pending", value: "\(job.pendingIDs.count)")
                    LCWInfoRow(title: "Failed", value: "\(job.failedIDs.count)")
                    LCWInfoRow(title: "Verified bytes", value: LCWFormatters.bytes(job.verifiedBytes))
                    LCWInfoRow(title: "Expected bytes", value: LCWFormatters.bytes(job.expectedBytes))
                } else {
                    Text("No sync job reported yet.").font(.caption).foregroundStyle(AppTheme.subtle)
                }
                if let plan = coordinator.plan {
                    LCWInfoRow(title: "Metadata entries", value: "\(plan.metadataCount)")
                    LCWInfoRow(title: "Artwork entries", value: "\(plan.artworkCount)")
                    LCWInfoRow(title: "Lyrics entries", value: "\(plan.lyricsCount)")
                    LCWInfoRow(title: "Offline audio", value: LCWFormatters.bytes(plan.offlineBytes))
                }
            }

            Section("Actions") {
                Button("Test Connection") {
                    coordinator.requestWatchState()
                    coordinator.refreshConnection()
                }
                Button("Request Playback Snapshot") {
                    coordinator.requestWatchState()
                }
                Button("Request Watch Capabilities") {
                    coordinator.requestWatchState()
                }
                Button("Retry Failed Transfers") {
                    coordinator.retrySync()
                }
                Button("Reset Application-Level Pairing", role: .destructive) {
                    confirmReset = true
                }
            }

            Section("Note") {
                Text("Diagnostics stay on this device. No authentication tokens, pairing codes or account identifiers are stored or shown here.")
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
            }
        }
        .navigationTitle("Watch Diagnostics")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
        .confirmationDialog("Reset pairing?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Reset Pairing", role: .destructive) {
                coordinator.removeWatch(removeLocalData: true)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes the Apple Watch from Listenify on this iPhone. The watch app returns to setup.")
        }
    }
}
#endif
