import SwiftUI

/// Watch Settings, kept short: Playback, Sync, Storage, Connection and About.
/// Everything the iPhone owns (playback mode, pairing, account) is only shown
/// as a plain value, never duplicated as a control.
struct LWSettingsView: View {
    @EnvironmentObject private var app: LWAppCoordinator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @AppStorage("lcw.preferWiFi") private var preferWiFi = true
    @AppStorage("lcw.allowCellular") private var allowCellular = false

    private let rowFont = Font.system(.footnote, design: .rounded)
    private let valueFont = Font.system(.caption, design: .rounded)

    private var featuredTint: Color {
        LWArtworkStore.shared.color(for: app.playback.snapshot?.track?.artworkID)
    }

    var body: some View {
        List {
            Section {
                valueRow("Playback Mode", value: playbackModeTitle)

                Toggle(isOn: Binding(
                    get: { app.playback.snapshot?.shuffleEnabled == true },
                    set: { app.playback.setShuffle($0) }
                )) {
                    Text("Shuffle")
                        .font(rowFont)
                }
                .accessibilityLabel("Shuffle")

                Toggle(isOn: Binding(
                    get: { app.serverStreamEnabled },
                    set: { app.setServerStreamEnabled($0) }
                )) {
                    Text("Server Stream")
                        .font(rowFont)
                }
                .accessibilityLabel("Server Stream")
                .accessibilityHint("Search and play music directly on this Apple Watch")
            } header: {
                Text("Playback")
            } footer: {
                Text("Server Stream lets this Apple Watch search and play music directly, even without an iPhone.")
                    .font(.system(.caption2, design: .rounded))
                    .foregroundStyle(LWPalette.secondaryText)
            }

            Section {
                valueRow("Status", value: app.phaseTitle)
                actionRow("Sync Now") {
                    app.requestSync()
                }
                Toggle(isOn: $preferWiFi) {
                    Text("Prefer Wi-Fi")
                        .font(rowFont)
                }
                .accessibilityLabel("Prefer Wi-Fi")
                Toggle(isOn: $allowCellular) {
                    Text("Allow Cellular")
                        .font(rowFont)
                }
                .accessibilityLabel("Allow cellular transfers")
            } header: {
                Text("Synchronization")
            } footer: {
                Text("watchOS decides when transfers run, so timing is not guaranteed.")
                    .font(.system(.caption2, design: .rounded))
                    .foregroundStyle(LWPalette.secondaryText)
            }

            Section {
                valueRow("Music", value: LWFormat.bytes(app.syncStorageReport.audioBytes))
                valueRow("Artwork", value: LWFormat.bytes(app.syncStorageReport.artworkBytes))
                valueRow("Lyrics", value: LWFormat.bytes(LWLyricsCache.shared.totalBytes()))
            } header: {
                Text("On This Watch")
            }

            Section {
                HStack {
                    Text("Paired iPhone")
                        .font(rowFont)
                    Spacer(minLength: 0)
                    LWStatusDot(isOn: app.isReachable, onLabel: "Connected", offLabel: "Away")
                }
                .accessibilityElement(children: .combine)

                if !app.engine.isPaired {
                    NavigationLink {
                        LWEnterCodeView()
                    } label: {
                        Label("Connect to iPhone", systemImage: "iphone")
                            .font(rowFont)
                    }
                    .accessibilityIdentifier("watch.settings.connect")
                }

                if app.engine.isPaired {
                    Button(role: .destructive) {
                        LWHaptics.tap()
                        app.resetPairing()
                    } label: {
                        Text("Unpair Apple Watch")
                            .font(rowFont)
                            .frame(maxWidth: .infinity)
                    }
                    .listRowBackground(Color.clear)
                }

                actionRow("Refresh Connection") {
                    app.refreshConnection()
                }
            } header: {
                Text("Connection")
            } footer: {
                Text(app.engine.isPaired ? "Repair or change accounts in Devices on your iPhone." : "Not set up yet.")
                    .font(.system(.caption2, design: .rounded))
                    .foregroundStyle(LWPalette.secondaryText)
            }

            Section {
                widgetInstruction(
                    "Watch Face",
                    "Pick a color and screen in Watch Faces on this watch or in Manage Watch on iPhone. Then touch and hold the watch face, tap Edit, tap Complications, add Listenify and choose Follow Watch Face."
                )
                widgetInstruction(
                    "Control Center",
                    "Swipe up from the watch face, touch and hold, tap Edit, then add Listenify controls."
                )
                widgetInstruction(
                    "Smart Stack",
                    "Turn the Digital Crown up from the watch face, touch and hold a widget, then add Listenify."
                )
            } header: {
                Text("Watch Faces & Controls")
            } footer: {
                Text("Listenify widgets and controls are added directly on Apple Watch. No iPhone is needed.")
                    .font(.system(.caption2, design: .rounded))
                    .foregroundStyle(LWPalette.secondaryText)
            }

            Section {
                valueRow("Listenify", value: appVersion)
                valueRow("watchOS", value: app.deviceInfo?.systemVersion ?? "Unknown")
                valueRow("Reduce Motion", value: reduceMotion ? "On" : "Off")
                #if DEBUG
                NavigationLink {
                    LWDiagnosticsView()
                } label: {
                    Text("Diagnostics")
                        .font(rowFont)
                }
                #endif
            } header: {
                Text("About")
            }
        }
        .listStyle(.carousel)
        .listRowBackground(LWPalette.card)
        .tint(LWPalette.accent)
        .navigationTitle("Settings")
        .lkSolarium(tint: featuredTint)
    }

    private func valueRow(_ title: String, value: String) -> some View {
        HStack {
            Text(title)
                .font(rowFont)
            Spacer(minLength: 0)
            Text(value)
                .font(valueFont)
                .foregroundStyle(LWPalette.secondaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title): \(value)")
    }

    private func actionRow(_ title: String, action: @escaping () -> Void) -> some View {
        Button {
            LWHaptics.tap()
            action()
        } label: {
            Text(title)
                .font(rowFont)
                .frame(maxWidth: .infinity)
        }
        .listRowBackground(Color.clear)
    }

    private func widgetInstruction(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(rowFont.weight(.semibold))
            Text(detail)
                .font(.system(.caption2, design: .rounded))
                .foregroundStyle(LWPalette.secondaryText)
        }
        .padding(.vertical, 1)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title). \(detail)")
    }

    private var appVersion: String {
        let version = app.deviceInfo?.appVersion ?? "Unknown"
        if let build = app.deviceInfo?.buildNumber, !build.isEmpty {
            return "\(version) (\(build))"
        }
        return version
    }

    private var playbackModeTitle: String {
        switch app.playback.playbackMode {
        case .companion: return "Companion"
        case .independent: return "Independent"
        case .automatic: return "Automatic"
        }
    }
}
