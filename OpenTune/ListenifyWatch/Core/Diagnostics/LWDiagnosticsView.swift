#if DEBUG
import SwiftUI

/// Debug-only view of the WatchConnectivity and sync state. It never shows a
/// credential, and it does not exist in a Release build.
struct LWDiagnosticsView: View {
    @EnvironmentObject private var app: LWAppCoordinator
    @EnvironmentObject private var connection: LWConnectionStateStore
    @EnvironmentObject private var sync: LWSyncController
    @State private var showResetConfirmation = false
    @State private var message: String?

    var body: some View {
        List {
            connectionSection
            pairingSection
            messagesSection
            syncSection
            cacheSection
            actionsSection
            logSection
        }
        .navigationTitle("Diagnostics")
        .alert("Reset Listenify pairing?", isPresented: $showResetConfirmation) {
            Button("Cancel", role: .cancel) {}
            Button("Reset", role: .destructive) {
                app.resetPairing()
                message = "Pairing reset on this watch."
            }
        } message: {
            Text("This removes the Listenify link on this Apple Watch. It does not unpair the watch from your iPhone.")
        }
    }

    private var connectionSection: some View {
        Section("Connection") {
            row("Activation", connection.snapshot.activation.rawValue)
            row("State", connection.statusText)
            row("Reachable", app.isReachable ? "Yes" : "No")
            row("System paired", connection.snapshot.isSystemPaired ? "Yes" : "No")
            row("Companion installed", connection.snapshot.isCompanionInstalled ? "Yes" : "No")
            row("Pending transfers", "\(app.connectivity.pendingTransferCount)")
            if let latency = connection.lastLatencyMilliseconds {
                row("Last reply", "\(latency) ms")
            }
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
            row("App", app.appState == .ready ? "Ready" : "Setup")
            row("Protocol", "v\(LCWProtocol.currentVersion)")
            if let scope = UserDefaults.standard.string(forKey: LCWIdentity.accountScopeDefaultsKey) {
                row("Account scope", String(scope.prefix(8)) + "…")
            }
            if let device = app.deviceInfo {
                row("This watch", device.displayDescription)
                row("Listenify", device.appVersion)
            }
        }
    }

    private var messagesSection: some View {
        Section("Messages") {
            row("Last received", app.router.lastReceivedType?.rawValue ?? "—")
            row("Routed", "\(app.router.routedCount)")
            row("Rejected", "\(app.router.rejectedCount)")
            row("Playback revision", "\(app.playback.snapshot?.playbackRevision ?? 0)")
            row("Queue revision", "\(app.playback.queue?.revision ?? 0)")
            if let rejection = app.router.lastRejection {
                Text(rejection)
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        }
    }

    private var syncSection: some View {
        Section("Sync") {
            row("Phase", sync.phase.rawValue)
            row("Progress", "\(Int(sync.progress * 100))%")
            row("Complete", "\(sync.completedCount)")
            row("Pending", "\(sync.pendingCount)")
            row("Failed", "\(sync.failedCount)")
            if let last = sync.lastSyncAt {
                row("Last sync", last.formatted(date: .abbreviated, time: .shortened))
            }
        }
    }

    private var cacheSection: some View {
        Section("Storage") {
            row("Artwork cache", bytes(app.artwork.usageBytes()))
            row("Watch free", bytes(app.capabilities.availableStorageBytes))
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
            Button("Request sync") {
                app.requestSync()
                message = "Sync requested."
            }
            Button("Retry failed transfers") {
                sync.retryFailed()
                message = "Retrying failed transfers."
            }
            Button("Clear artwork cache") {
                app.artwork.purge()
                message = "Artwork cache cleared."
            }
            Button("Reset pairing", role: .destructive) {
                showResetConfirmation = true
            }
            if let message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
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
        }
        .font(.footnote)
    }

    private func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }
}
#endif
