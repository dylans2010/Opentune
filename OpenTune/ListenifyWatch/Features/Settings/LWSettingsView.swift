import SwiftUI

struct LWSettingsView: View {
    @EnvironmentObject private var app: LWAppCoordinator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @AppStorage("lcw.preferWiFi") private var preferWiFi = true
    @AppStorage("lcw.allowCellular") private var allowCellular = false

    var body: some View {
        List {
            Section {
                HStack {
                    Text("Playback Mode")
                        .font(.system(.footnote, design: .rounded))
                    Spacer(minLength: 0)
                    Text(playbackModeTitle)
                        .font(.system(.caption, design: .rounded))
                        .foregroundStyle(LWPalette.secondaryText)
                }
                .accessibilityElement(children: .combine)

                Toggle(isOn: Binding(
                    get: { app.playback.snapshot?.shuffleEnabled == true },
                    set: { app.playback.setShuffle($0) }
                )) {
                    Text("Shuffle")
                        .font(.system(.footnote, design: .rounded))
                }
                .accessibilityLabel("Shuffle")
            } header: {
                Text("Playback")
            } footer: {
                Text("The playback mode is chosen during setup in Listenify Connect on your iPhone.")
                    .font(.system(.caption2, design: .rounded))
                    .foregroundStyle(LWPalette.secondaryText)
            }

            Section {
                HStack {
                    Text("State")
                        .font(.system(.footnote, design: .rounded))
                    Spacer(minLength: 0)
                    Text(syncPhaseTitle)
                        .font(.system(.caption, design: .rounded))
                        .foregroundStyle(LWPalette.secondaryText)
                }
                .accessibilityElement(children: .combine)

                HStack {
                    Text("Pending")
                        .font(.system(.footnote, design: .rounded))
                    Spacer(minLength: 0)
                    Text("\(app.pendingMutationCount)")
                        .font(.system(.caption, design: .rounded).monospacedDigit())
                        .foregroundStyle(LWPalette.secondaryText)
                }
                .accessibilityElement(children: .combine)

                Button {
                    LWHaptics.tap()
                    app.requestSync()
                } label: {
                    Text("Sync Now")
                        .font(.system(.footnote, design: .rounded))
                        .frame(maxWidth: .infinity)
                }
                .listRowBackground(Color.clear)

                Button {
                    LWHaptics.tap()
                    app.requestRebuild()
                } label: {
                    Text("Send New Snapshot")
                        .font(.system(.footnote, design: .rounded))
                        .frame(maxWidth: .infinity)
                }
                .listRowBackground(Color.clear)
                .disabled(!app.isReachable)

                Toggle(isOn: $preferWiFi) {
                    Text("Prefer Wi-Fi")
                        .font(.system(.footnote, design: .rounded))
                }
                .accessibilityLabel("Prefer Wi-Fi")

                Toggle(isOn: $allowCellular) {
                    Text("Allow Cellular")
                        .font(.system(.footnote, design: .rounded))
                }
                .accessibilityLabel("Allow cellular transfers")
            } header: {
                Text("Synchronization")
            } footer: {
                Text("Transfers are best effort. watchOS decides when they run, so timing is not guaranteed.")
                    .font(.system(.caption2, design: .rounded))
                    .foregroundStyle(LWPalette.secondaryText)
            }

            Section {
                HStack {
                    Text("Reduce Motion")
                        .font(.system(.footnote, design: .rounded))
                    Spacer(minLength: 0)
                    LWStatusDot(isOn: reduceMotion, onLabel: "On", offLabel: "Off")
                }
                .accessibilityElement(children: .combine)

                HStack {
                    Text("Artwork Colours")
                        .font(.system(.footnote, design: .rounded))
                    Spacer(minLength: 0)
                    LWStatusDot(isOn: artworkAvailable, onLabel: "Ready", offLabel: "Not synced")
                }
                .accessibilityElement(children: .combine)
            } header: {
                Text("Appearance")
            } footer: {
                Text("Reduce Motion follows the watch system setting. Colours come from the album artwork the iPhone sent.")
                    .font(.system(.caption2, design: .rounded))
                    .foregroundStyle(LWPalette.secondaryText)
            }

            Section {
                let report = app.syncStorageReport
                HStack {
                    Text("Music")
                        .font(.system(.footnote, design: .rounded))
                    Spacer(minLength: 0)
                    Text(LWFormat.bytes(report.audioBytes))
                        .font(.system(.caption, design: .rounded).monospacedDigit())
                        .foregroundStyle(LWPalette.secondaryText)
                }
                .accessibilityElement(children: .combine)

                HStack {
                    Text("Artwork")
                        .font(.system(.footnote, design: .rounded))
                    Spacer(minLength: 0)
                    Text(LWFormat.bytes(report.artworkBytes))
                        .font(.system(.caption, design: .rounded).monospacedDigit())
                        .foregroundStyle(LWPalette.secondaryText)
                }
                .accessibilityElement(children: .combine)

                HStack {
                    Text("Lyrics")
                        .font(.system(.footnote, design: .rounded))
                    Spacer(minLength: 0)
                    Text(LWFormat.bytes(LWLyricsCache.shared.totalBytes()))
                        .font(.system(.caption, design: .rounded).monospacedDigit())
                        .foregroundStyle(LWPalette.secondaryText)
                }
                .accessibilityElement(children: .combine)

                HStack {
                    Text("Available")
                        .font(.system(.footnote, design: .rounded))
                    Spacer(minLength: 0)
                    Text(LWFormat.bytes(report.availableBytes))
                        .font(.system(.caption, design: .rounded).monospacedDigit())
                        .foregroundStyle(LWPalette.secondaryText)
                }
                .accessibilityElement(children: .combine)
            } header: {
                Text("Storage")
            }

            Section {
                HStack {
                    Text("Paired iPhone")
                        .font(.system(.footnote, design: .rounded))
                    Spacer(minLength: 0)
                    LWStatusDot(isOn: app.isReachable, onLabel: "Connected", offLabel: "Away")
                }
                .accessibilityElement(children: .combine)

                HStack {
                    Text("Listenify pairing")
                        .font(.system(.footnote, design: .rounded))
                    Spacer(minLength: 0)
                    Text(app.pairingState.title)
                        .font(.system(.caption, design: .rounded))
                        .foregroundStyle(LWPalette.secondaryText)
                        .lineLimit(1)
                }
                .accessibilityElement(children: .combine)

                HStack {
                    Text("Watch revision")
                        .font(.system(.footnote, design: .rounded))
                    Spacer(minLength: 0)
                    Text("\(app.watchRevision)")
                        .font(.system(.caption, design: .rounded).monospacedDigit())
                        .foregroundStyle(LWPalette.secondaryText)
                }
                .accessibilityElement(children: .combine)

                HStack {
                    Text("Imported")
                        .font(.system(.footnote, design: .rounded))
                    Spacer(minLength: 0)
                    Text("\(app.importedSongCount) songs · \(app.importedPlaylistCount) playlists")
                        .font(.system(.caption, design: .rounded).monospacedDigit())
                        .foregroundStyle(LWPalette.secondaryText)
                }
                .accessibilityElement(children: .combine)

                if !app.engine.isPaired {
                    NavigationLink {
                        LWEnterCodeView()
                    } label: {
                        Label("Connect to iPhone", systemImage: "iphone")
                            .font(.system(.footnote, design: .rounded))
                    }
                    .accessibilityIdentifier("watch.settings.connect")
                }

                if app.engine.isPaired {
                    Button(role: .destructive) {
                        LWHaptics.tap()
                        app.resetPairing()
                    } label: {
                        Text("Unpair Apple Watch")
                            .font(.system(.footnote, design: .rounded))
                            .frame(maxWidth: .infinity)
                    }
                    .listRowBackground(Color.clear)
                }

                Button {
                    LWHaptics.tap()
                    app.refreshConnection()
                } label: {
                    Text("Refresh Connection")
                        .font(.system(.footnote, design: .rounded))
                        .frame(maxWidth: .infinity)
                }
                .listRowBackground(Color.clear)
            } header: {
                Text("Connectivity")
            } footer: {
                Text("Repairing, changing accounts or removing this Apple Watch happens in Listenify Connect on your iPhone.")
                    .font(.system(.caption2, design: .rounded))
                    .foregroundStyle(LWPalette.secondaryText)
            }

            Section {
                infoRow("Listenify", value: appVersion)
                infoRow("Protocol", value: "WSE v\(WSEConstants.protocolVersion)")
                infoRow("watchOS", value: app.deviceInfo?.systemVersion ?? "Unknown")
                infoRow("Crown volume", value: app.capabilities.supportsCrownVolume ? "Available" : "Not available")
                infoRow("Independent playback", value: app.capabilities.supportsIndependentPlayback ? "Available" : "Not available")
            } header: {
                Text("About")
            } footer: {
                Text("Capabilities are reported by this Apple Watch and the connected iPhone. An unavailable capability is shown, never simulated.")
                    .font(.system(.caption2, design: .rounded))
                    .foregroundStyle(LWPalette.secondaryText)
            }
        }
        .listStyle(.carousel)
        .navigationTitle("Settings")
    }

    private func infoRow(_ title: String, value: String) -> some View {
        HStack {
            Text(title)
                .font(.system(.caption, design: .rounded))
            Spacer(minLength: 0)
            Text(value)
                .font(.system(.caption, design: .rounded))
                .foregroundStyle(LWPalette.secondaryText)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title): \(value)")
    }

    private var appVersion: String {
        let version = app.deviceInfo?.appVersion ?? "Unknown"
        if let build = app.deviceInfo?.buildNumber, !build.isEmpty {
            return "\(version) (\(build))"
        }
        return version
    }

    private var playbackModeTitle: String {
        switch app.playback.snapshot?.playbackMode ?? .companion {
        case .companion: return "Companion"
        case .independent: return "Independent"
        case .automatic: return "Automatic"
        }
    }

    private var syncPhaseTitle: String {
        app.phaseTitle
    }

    private var artworkAvailable: Bool {
        guard let id = app.playback.snapshot?.track?.artworkID else { return false }
        return LWArtworkStore.fileURL(for: id) != nil
    }
}
