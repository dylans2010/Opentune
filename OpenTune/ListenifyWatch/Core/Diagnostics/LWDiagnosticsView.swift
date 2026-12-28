#if DEBUG
import SwiftUI

/// Debug-only view of the WatchSyncEngine state. It never shows credentials,
/// pairing codes or account ids, and it does not exist in a Release build.
struct LWDiagnosticsView: View {
    @EnvironmentObject private var app: LWAppCoordinator
    @EnvironmentObject private var connection: LWConnectionStateStore
    @State private var showResetConfirmation = false
    @State private var showExported = false
    @State private var exportedText = ""
    @State private var message: String?

    var body: some View {
        List {
            connectionSection
            pairingSection
            syncSection
            storageSection
            timingsSection
            diagnosticsActionsSection
            actionsSection
            logSection
        }
        .navigationTitle("Diagnostics")
        .alert("Unpair Apple Watch?", isPresented: $showResetConfirmation) {
            Button("Cancel", role: .cancel) {}
            Button("Unpair", role: .destructive) {
                app.resetPairing()
                message = "Pairing removed on this watch."
            }
        } message: {
            Text("This removes the Listenify link on this Apple Watch. It does not unpair the watch from your iPhone.")
        }
        .sheet(isPresented: $showExported) {
            ScrollView {
                Text(exportedText)
                    .font(.system(.caption2, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(4)
            }
        }
    }

    private var connectionSection: some View {
        Section("Connection") {
            row("Activation", connection.snapshot.activation.rawValue)
            row("State", connection.statusText)
            row("Reachable", app.isReachable ? "Yes" : "No")
            row("Companion installed", connection.snapshot.isCompanionInstalled ? "Yes" : "No")
            row("Pending transfers", "\(app.session.pendingTransferCount)")
            row("Content pending", app.session.hasContentPending ? "Yes" : "No")
            if let failure = connection.lastFailure {
                Text(failure)
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        }
    }

    private var pairingSection: some View {
        Section("Pairing") {
            row("State", app.pairingState.title)
            row("Paired", app.engine.isPaired ? "Yes" : "No")
            row("Protocol", "v\(WSEConstants.protocolVersion) · schema \(WSEConstants.schemaVersion)")
            row("Migrated from LCW", app.engine.state.migratedFromLegacy ? "Yes" : "No")
            if let peer = app.engine.state.peerDevice {
                row("Paired iPhone", peer.deviceName.isEmpty ? "iPhone" : peer.deviceName)
                row("iPhone app", peer.appVersion.isEmpty ? "—" : peer.appVersion)
            }
            if let scope = app.accountScope {
                row("Account scope", String(scope.prefix(8)) + "…")
            }
            let report = app.engine.healthReport()
            row("Sync state", report.syncState.title)
            if let error = report.lastError {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        }
    }

    private var syncSection: some View {
        Section("Synchronization") {
            row("Phase", app.phaseTitle)
            if let fraction = app.progressFraction {
                row("Progress", "\(Int((fraction * 100).rounded()))%")
            } else {
                row("Progress", "Indeterminate")
            }
            if let progress = app.engine.state.snapshotProgress {
                row("Parts received", "\(progress.receivedCount) of \(progress.segmentCount)")
                row("Parts bytes", bytes(progress.receivedBytes))
            }
            row("Imported songs", "\(app.importedSongCount)")
            row("Imported playlists", "\(app.importedPlaylistCount)")
            row("Watch revision", "\(app.watchRevision)")
            row("Pending mutations", "\(app.pendingMutationCount)")
            row("Pending audio offers", "\(app.engine.pendingAudioOfferCount)")
            row("Retry count", "\(app.engine.state.retryCount)")
            if let last = app.engine.state.lastSyncAt {
                row("Last sync", last.formatted(date: .abbreviated, time: .shortened))
            } else {
                row("Last sync", "Never")
            }
            epochRow
        }
    }

    private var epochRow: some View {
        let report = app.engine.healthReport()
        return Group {
            row("Snapshot bytes", bytes(report.snapshotBytes))
            row("Events logged", "\(report.recentEvents.count)")
        }
    }

    private var storageSection: some View {
        Section("Storage") {
            let report = app.engine.storageReport()
            row("Music", bytes(report.audioBytes))
            row("Artwork cache", bytes(report.artworkBytes))
            row("Metadata", bytes(report.metadataBytes))
            row("Available", bytes(report.availableBytes))
            row("Audio files", "\(app.engine.audioDownloads().count)")
        }
    }

    private var timingsSection: some View {
        Section("Timings") {
            let timings = app.engine.healthReport().timings
            if timings.isEmpty {
                Text("No measured steps yet")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(timings.reversed())) { sample in
                    row(sample.stage, String(format: "%.2f s", sample.durationSeconds))
                }
            }
        }
    }

    private var diagnosticsActionsSection: some View {
        Section("Debug Actions") {
            Button("Force library bootstrap") {
                app.engine.debugForceBootstrap()
                message = "Asked the iPhone for a fresh library copy."
            }
            Button("Force incremental sync") {
                app.engine.debugForceIncremental()
                message = "Asked the iPhone to reconcile changes."
            }
            Button("Simulate duplicate mutation") {
                app.engine.debugSimulateDuplicateMutation()
                message = "Duplicate mutation armed for the next favourite change."
            }
            Button("Simulate outdated revision") {
                app.engine.debugSimulateOutdatedRevision()
                message = "Next mutation will use an outdated base revision."
            }
            Button("Simulate corrupted snapshot") {
                app.engine.debugSimulateCorruptSnapshot()
                message = "Next received snapshot part will be corrupted once."
            }
            Button("Export sanitized diagnostics") {
                exportedText = app.engine.exportedDiagnostics()
                showExported = true
            }
            if let message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var actionsSection: some View {
        Section("Actions") {
            Button("Test connection") {
                app.refreshConnection()
                message = "Connection checked."
            }
            Button("Request playback snapshot") {
                app.requestPlaybackSnapshot()
                message = "Asked your iPhone for playback state."
            }
            Button("Sync Now") {
                app.requestSync()
                message = "Sync requested."
            }
            Button("Send New Snapshot") {
                app.requestRebuild()
                message = "Asked your iPhone for a fresh library copy."
            }
            Button("Clear artwork cache") {
                app.artwork.purge()
                message = "Artwork cache cleared."
            }
            Button("Unpair Apple Watch", role: .destructive) {
                showResetConfirmation = true
            }
        }
    }

    private var logSection: some View {
        Section("Recent") {
            let entries = LWDiagnostics.shared.snapshot().prefix(8)
            if entries.isEmpty {
                Text("No messages yet")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(entries)) { entry in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.messageType?.rawValue ?? entry.direction.rawValue)
                            .font(.footnote.weight(.medium))
                        Text("\(entry.direction.rawValue) · \(entry.bytes) B · \(entry.date.formatted(date: .omitted, time: .standard))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .font(.footnote)
    }

    private func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, value), countStyle: .file)
    }
}
#endif
