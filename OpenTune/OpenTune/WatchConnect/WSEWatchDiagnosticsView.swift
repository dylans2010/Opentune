import SwiftUI
import UIKit

/// Synchronization diagnostics. Shows state and counts only — no pairing
/// codes, secrets, tokens or account identifiers. Debug-only fault tools sit
/// behind `#if DEBUG`.
struct WSEWatchDiagnosticsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var engine = WSEEngineCoordinator.shared
    @State private var exported: String?
    @State private var confirmUnpair = false

    var body: some View {
        List {
            Section("WatchConnectivity") {
                LCWInfoRow(title: "Activation", value: engine.session.activation.rawValue)
                LCWInfoRow(title: "System paired", value: engine.session.isWatchPaired ? "Yes" : "No")
                LCWInfoRow(title: "Listenify installed", value: engine.session.isWatchAppInstalled ? "Yes" : "No")
                LCWInfoRow(title: "Reachable", value: engine.session.isReachable ? "Yes" : "No")
                LCWInfoRow(title: "Messages received", value: "\(engine.session.messageCount)")
                LCWInfoRow(title: "Files received", value: "\(engine.session.fileTransferCount)")
                LCWInfoRow(title: "Outstanding transfers", value: "\(engine.session.outstandingTransferCount)")
                if let error = engine.session.lastError {
                    LCWInfoRow(title: "Session error", value: error)
                }
            }

            Section("Pairing") {
                LCWInfoRow(title: "Paired", value: engine.isPaired ? "Yes" : "No")
                LCWInfoRow(title: "Protocol version", value: "\(engine.pairing.credential?.negotiated.protocolVersion ?? WSEConstants.protocolVersion)")
                LCWInfoRow(title: "Schema version", value: "\(engine.pairing.credential?.negotiated.schemaVersion ?? WSEConstants.schemaVersion)")
                LCWInfoRow(title: "Migrated from legacy", value: engine.pairing.record.migratedFromLegacy ? "Yes" : "No")
                LCWInfoRow(title: "Authorization", value: WSEKeychain.data(account: WSEConstants.keychainAuthorization) != nil ? "Stored" : "Not stored")
            }

            Section("Synchronization") {
                LCWInfoRow(title: "State", value: engine.syncState.rawValue)
                LCWInfoRow(title: "iPhone revision", value: "\(engine.libraryRevision)")
                LCWInfoRow(title: "Watch revision", value: "\(engine.watchRevision)")
                LCWInfoRow(title: "Snapshot size", value: LCWFormatters.bytes(engine.state.snapshotCompressedBytes))
                LCWInfoRow(title: "Pending transfers", value: "\(engine.transferProgress.total - engine.transferProgress.completed - engine.transferProgress.failed)")
                LCWInfoRow(title: "Outstanding acknowledgments", value: "\(engine.transferProgress.awaitingAck)")
                LCWInfoRow(title: "Retry count", value: "\(engine.state.queue.tasks.reduce(0) { $0 + $1.attempts })")
                LCWInfoRow(title: "Journal range", value: "\(engine.state.journal.oldestRevision)…\(engine.state.journal.latestRevision)")
                LCWInfoRow(title: "Imported songs", value: "\(engine.importedSongCount)")
                LCWInfoRow(title: "Imported playlists", value: "\(engine.importedPlaylistCount)")
                LCWInfoRow(title: "Last error", value: engine.lastError ?? engine.state.syncStatus.lastError ?? "None")
            }

            Section("Execution") {
                LCWInfoRow(title: "Lifecycle phase", value: engine.execution.phase.rawValue)
                LCWInfoRow(title: "Foreground sync active", value: engine.execution.isForegroundSyncActive ? "Yes" : "No")
                LCWInfoRow(title: "Idle timer disabled", value: engine.execution.idleTimer.isHoldingIdleTimer ? "Yes" : "No")
                LCWInfoRow(title: "Background assertions", value: "\(engine.execution.background.activeCount)")
                LCWInfoRow(title: "Low Power Mode", value: engine.execution.power.isLowPowerMode ? "On" : "Off")
                LCWInfoRow(title: "Thermal", value: engine.execution.thermal.label)
                LCWInfoRow(title: "Optional transfers allowed", value: engine.execution.canRunOptionalTransfers ? "Yes" : "Deferred")
            }

            if !engine.healthReport.timings.isEmpty {
                Section("Measured timings") {
                    ForEach(engine.healthReport.timings.suffix(12)) { sample in
                        LCWInfoRow(title: sample.stage, value: String(format: "%.3fs", sample.durationSeconds))
                    }
                }
            }

            Section("Actions") {
                Button("Refresh") {
                    engine.session.refreshState()
                    engine.refreshHealthReport()
                }
                Button("Export Sanitized Diagnostics") {
                    exported = engine.sanitizedDiagnosticsExport()
                }
                Button("Retry Failed Transfers") {
                    engine.syncNow()
                }
                Button("Unpair Apple Watch", role: .destructive) {
                    confirmUnpair = true
                }
            }

            #if DEBUG
            Section("Debug Fault Injection") {
                Button("Force Library Bootstrap") { engine.debugForceBootstrap() }
                Button("Force Incremental Sync") { engine.debugForceIncremental() }
                Button("Simulate Missing Acknowledgment") { engine.debugSimulateMissingAcknowledgment() }
                Button("Simulate Corrupted Snapshot") { engine.debugSimulateCorruptedSnapshot() }
                Button("Simulate Interrupted Import") { engine.debugSimulateInterruptedImport() }
                Button("Simulate Duplicate Mutation") { engine.debugSimulateDuplicateMutation() }
                Button("Simulate Outdated Revision") { engine.debugSimulateOutdatedRevision() }
            }
            #endif

            Section("Note") {
                Text("Diagnostics stay on this device. No authentication tokens, pairing codes, secrets or account identifiers are stored or shown here.")
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
            }
        }
        .navigationTitle("Synchronization Diagnostics")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
        .task {
            engine.refreshHealthReport()
        }
        .sheet(isPresented: Binding(get: { exported != nil }, set: { if !$0 { exported = nil } })) {
            NavigationStack {
                ScrollView {
                    Text(exported ?? "")
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .padding()
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .navigationTitle("Sanitized Diagnostics")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { exported = nil }
                    }
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Copy") {
                            UIPasteboard.general.string = exported
                        }
                    }
                }
            }
        }
        .confirmationDialog("Unpair Apple Watch?", isPresented: $confirmUnpair, titleVisibility: .visible) {
            Button("Unpair Apple Watch", role: .destructive) {
                engine.unpair()
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes the Apple Watch from Listenify on this iPhone. Apple's own watch pairing is not changed.")
        }
    }
}
