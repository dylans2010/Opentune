import SwiftUI

struct LWDownloadsView: View {
    @EnvironmentObject private var app: LWAppCoordinator

    @State private var pendingRemoval: LWDownloadItem?
    @State private var showRemovalConfirmation = false

    var body: some View {
        let report = app.sync.storageReport()
        List {
            Section {
                HStack(spacing: 9) {
                    LWProgressRing(progress: app.sync.progress, size: 46)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(phaseTitle)
                            .font(.system(.footnote, design: .rounded).weight(.semibold))
                        Text(summaryLine)
                            .font(.system(.caption2, design: .rounded))
                            .foregroundStyle(LWPalette.secondaryText)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }
                .listRowBackground(Color.clear)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(phaseTitle). \(summaryLine)")

                if let current = app.sync.currentItemTitle {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.down.circle")
                            .font(.caption2)
                            .foregroundStyle(LWPalette.accent)
                        Text(current)
                            .font(.system(.caption2, design: .rounded))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .listRowBackground(Color.clear)
                }
            }

            Section {
                switch app.sync.phase {
                case .transferring, .preparing, .verifying:
                    LWPrimaryButton(title: "Pause", systemImage: "pause.fill") { app.sync.pause() }
                        .listRowBackground(Color.clear)
                case .paused:
                    LWPrimaryButton(title: "Resume", systemImage: "play.fill") { app.sync.resume() }
                        .listRowBackground(Color.clear)
                case .failed:
                    LWPrimaryButton(title: "Retry Failed", systemImage: "arrow.clockwise") { app.sync.retryFailed() }
                        .listRowBackground(Color.clear)
                default:
                    LWPrimaryButton(title: "Sync Now", systemImage: "arrow.triangle.2.circlepath") { app.requestSync() }
                        .listRowBackground(Color.clear)
                }

                if app.sync.failedCount > 0 {
                    Button {
                        app.sync.retryFailed()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "exclamationmark.triangle")
                                .font(.caption2)
                                .foregroundStyle(LWPalette.warning)
                            Text("Retry \(app.sync.failedCount) failed")
                                .font(.system(.caption, design: .rounded))
                            Spacer(minLength: 0)
                        }
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.clear)
                    .accessibilityLabel("Retry \(app.sync.failedCount) failed transfers")
                }

                if app.sync.pendingCount > 0 {
                    Button(role: .destructive) {
                        app.sync.cancelPending()
                    } label: {
                        Text("Cancel \(app.sync.pendingCount) Pending")
                            .font(.system(.caption, design: .rounded))
                            .frame(maxWidth: .infinity)
                    }
                    .listRowBackground(Color.clear)
                }
            }

            Section {
                if app.sync.pendingDownloads.isEmpty {
                    Text("Nothing is waiting to transfer.")
                        .font(.system(.caption2, design: .rounded))
                        .foregroundStyle(LWPalette.secondaryText)
                } else {
                    ForEach(app.sync.pendingDownloads) { item in
                        Button {
                            pendingRemoval = item
                            showRemovalConfirmation = true
                        } label: {
                            HStack(spacing: 6) {
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(item.title)
                                        .font(.system(.footnote, design: .rounded).weight(.medium))
                                        .lineLimit(1)
                                    Text(item.artist)
                                        .font(.system(.caption2, design: .rounded))
                                        .foregroundStyle(LWPalette.secondaryText)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                VStack(alignment: .trailing, spacing: 2) {
                                    LWTransferStatePill(state: item.state)
                                    Text(LWFormat.bytes(item.byteSize))
                                        .font(.system(size: 9, design: .rounded))
                                        .foregroundStyle(LWPalette.secondaryText)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(item.title), \(item.artist), \(item.state.rawValue)")
                    }
                }
            } header: {
                Text("Transfers")
            }

            Section {
                storageRow("Downloaded music", value: LWFormat.bytes(report.audioBytes))
                storageRow("Artwork", value: LWFormat.bytes(report.artworkBytes))
                storageRow("Metadata", value: LWFormat.bytes(report.metadataBytes))
                storageRow("Space available", value: LWFormat.bytes(report.availableBytes))
                storageRow("Storage limit", value: report.limitBytes > 0 ? LWFormat.bytes(report.limitBytes) : "No limit set")
            } header: {
                Text("Storage")
            } footer: {
                Text("Sizes are measured by this Apple Watch. Available space is what the system reports, not total capacity.")
                    .font(.system(.caption2, design: .rounded))
                    .foregroundStyle(LWPalette.secondaryText)
            }

            if let last = app.sync.lastSyncAt {
                Section {
                    Text("Last synced \(LWFormat.relative(last))")
                        .font(.system(.caption2, design: .rounded))
                        .foregroundStyle(LWPalette.secondaryText)
                }
            }
        }
        .listStyle(.carousel)
        .navigationTitle("Downloads")
        .confirmationDialog(
            "Remove this download from your Apple Watch?",
            isPresented: $showRemovalConfirmation,
            titleVisibility: .visible
        ) {
            Button("Remove Download", role: .destructive) {
                if let pendingRemoval {
                    app.sync.removeDownload(id: pendingRemoval.id)
                    LWHaptics.success()
                }
                pendingRemoval = nil
            }
            Button("Keep", role: .cancel) { pendingRemoval = nil }
        } message: {
            Text("The song stays in your Listenify library and on your iPhone.")
        }
    }

    private func storageRow(_ title: String, value: String) -> some View {
        HStack {
            Text(title)
                .font(.system(.caption, design: .rounded))
            Spacer(minLength: 0)
            Text(value)
                .font(.system(.caption, design: .rounded).monospacedDigit())
                .foregroundStyle(LWPalette.secondaryText)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title): \(value)")
    }

    private var phaseTitle: String {
        switch app.sync.phase {
        case .idle: return "Not Syncing"
        case .preparing: return "Preparing"
        case .transferring: return "Syncing Music"
        case .verifying: return "Verifying Files"
        case .finished: return "Up to Date"
        case .paused: return "Paused"
        case .failed: return "Sync Needs Attention"
        }
    }

    private var summaryLine: String {
        if app.sync.expectedBytes > 0 {
            return "\(app.sync.completedCount) done · \(app.sync.pendingCount) left · \(LWFormat.bytes(app.sync.transferredBytes)) of \(LWFormat.bytes(app.sync.expectedBytes))"
        }
        return "\(app.sync.completedCount) done · \(app.sync.pendingCount) waiting"
    }
}
