import SwiftUI

/// Offline music on the watch. Lists the real audio files Listenify received
/// from the iPhone, audio offers in flight, and the measured storage usage.
struct LWDownloadsView: View {
    @EnvironmentObject private var app: LWAppCoordinator
    @State private var pendingRemoval: WSEWatchAudioDownload?

    var body: some View {
        let report = app.syncStorageReport
        let downloads = app.engine.audioDownloads()
        let offers = app.engine.state.pendingAudioOffers
        List {
            Section {
                HStack(spacing: 9) {
                    LWProgressRing(progress: app.progressFraction ?? 0, size: 46)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(app.phaseTitle)
                            .font(.system(.footnote, design: .rounded).weight(.semibold))
                        Text(app.phaseDetail)
                            .font(.system(.caption2, design: .rounded))
                            .foregroundStyle(LWPalette.secondaryText)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }
                .listRowBackground(Color.clear)
                .accessibilityElement(children: .combine)
            }

            Section {
                LWPrimaryButton(title: "Sync Now", systemImage: "arrow.triangle.2.circlepath") {
                    app.requestSync()
                }
                .listRowBackground(Color.clear)

                Button {
                    app.requestRebuild()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "square.and.arrow.down")
                            .font(.caption2)
                            .foregroundStyle(LWPalette.accent)
                        Text("Send New Snapshot")
                            .font(.system(.caption, design: .rounded))
                        Spacer(minLength: 0)
                    }
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
            } footer: {
                Text("Sync uses queued WatchConnectivity transfers. watchOS decides when they run; timing is not guaranteed.")
                    .font(.system(.caption2, design: .rounded))
                    .foregroundStyle(LWPalette.secondaryText)
            }

            if !offers.isEmpty {
                Section("Incoming") {
                    ForEach(offers) { offer in
                        HStack(spacing: 6) {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(offer.title ?? offer.itemID)
                                    .font(.system(.footnote, design: .rounded).weight(.medium))
                                    .lineLimit(1)
                                Text(offer.artist ?? "")
                                    .font(.system(.caption2, design: .rounded))
                                    .foregroundStyle(LWPalette.secondaryText)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            Text(LWFormat.bytes(offer.byteSize))
                                .font(.system(size: 9, design: .rounded))
                                .foregroundStyle(LWPalette.secondaryText)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }

            Section {
                if downloads.isEmpty {
                    Text("No music is stored on this watch for offline use. Listenify only sends files it owns on your iPhone.")
                        .font(.system(.caption2, design: .rounded))
                        .foregroundStyle(LWPalette.secondaryText)
                } else {
                    ForEach(downloads) { download in
                        Button {
                            pendingRemoval = download
                        } label: {
                            HStack(spacing: 6) {
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(download.title ?? download.itemID)
                                        .font(.system(.footnote, design: .rounded).weight(.medium))
                                        .lineLimit(1)
                                    Text(download.artist ?? "")
                                        .font(.system(.caption2, design: .rounded))
                                        .foregroundStyle(LWPalette.secondaryText)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                Text(LWFormat.bytes(download.byteSize))
                                    .font(.system(size: 9, design: .rounded))
                                    .foregroundStyle(LWPalette.secondaryText)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(download.title ?? download.itemID), \(LWFormat.bytes(download.byteSize)). Remove from watch.")
                    }
                }
            } header: {
                Text("On This Watch")
            } footer: {
                Text("Removing a song removes Listenify's copy from the watch. It never removes the song from your library on the iPhone.")
                    .font(.system(.caption2, design: .rounded))
                    .foregroundStyle(LWPalette.secondaryText)
            }

            Section {
                storageRow("Downloaded music", value: LWFormat.bytes(report.audioBytes))
                storageRow("Artwork", value: LWFormat.bytes(report.artworkBytes))
                storageRow("Metadata", value: LWFormat.bytes(report.metadataBytes))
                storageRow("Available", value: LWFormat.bytes(report.availableBytes))
            } header: {
                Text("Storage")
            }
        }
        .listStyle(.carousel)
        .navigationTitle("Downloads")
        .confirmationDialog(
            "Remove from Apple Watch?",
            isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
            titleVisibility: .visible
        ) {
            Button("Remove", role: .destructive) {
                if let download = pendingRemoval {
                    app.engine.removeAudio(itemID: download.itemID)
                }
                pendingRemoval = nil
            }
            Button("Cancel", role: .cancel) { pendingRemoval = nil }
        } message: {
            Text("Only the copy on this watch is removed.")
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
    }
}
