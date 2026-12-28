import SwiftUI

struct LWDevicesView: View {
    @EnvironmentObject private var app: LWAppCoordinator

    var body: some View {
        List {
            Section {
                HStack(spacing: 8) {
                    Image(systemName: "applewatch")
                        .font(.system(size: 16))
                        .foregroundStyle(LWPalette.accent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(app.deviceInfo?.deviceName ?? "This Apple Watch")
                            .font(.system(.footnote, design: .rounded).weight(.semibold))
                            .lineLimit(1)
                        Text(app.deviceInfo?.displayDescription ?? "Listenify Watch")
                            .font(.system(.caption2, design: .rounded))
                            .foregroundStyle(LWPalette.secondaryText)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .listRowBackground(Color.clear)
            }

            Section {
                statusRow(title: "Listenify pairing", value: app.pairingState.title, isGood: app.engine.isPaired)
                statusRow(title: "iPhone", value: app.isReachable ? "Reachable" : "Not reachable", isGood: app.isReachable)
                HStack {
                    Text("Playback")
                        .font(.system(.caption, design: .rounded))
                    Spacer(minLength: 0)
                    Text(playbackModeTitle)
                        .font(.system(.caption, design: .rounded))
                        .foregroundStyle(LWPalette.secondaryText)
                }
                .accessibilityElement(children: .combine)

                if let last = app.engine.state.lastSyncAt {
                    HStack {
                        Text("Last sync")
                            .font(.system(.caption, design: .rounded))
                        Spacer(minLength: 0)
                        Text(LWFormat.relative(last))
                            .font(.system(.caption, design: .rounded))
                            .foregroundStyle(LWPalette.secondaryText)
                    }
                    .accessibilityElement(children: .combine)
                } else {
                    HStack {
                        Text("Last sync")
                            .font(.system(.caption, design: .rounded))
                        Spacer(minLength: 0)
                        Text("Never")
                            .font(.system(.caption, design: .rounded))
                            .foregroundStyle(LWPalette.secondaryText)
                    }
                }
            } header: {
                Text("Connection")
            }

            Section {
                Button {
                    app.refreshConnection()
                    LWHaptics.tap()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.clockwise").font(.caption2)
                        Text("Refresh Connection").font(.system(.caption, design: .rounded))
                        Spacer(minLength: 0)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Refresh the connection")

                Button {
                    LWHaptics.tap()
                    app.requestSync()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.triangle.2.circlepath").font(.caption2)
                        Text("Request Sync").font(.system(.caption, design: .rounded))
                        Spacer(minLength: 0)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Ask the iPhone to sync music")
            } header: {
                Text("Actions")
            } footer: {
                Text("Changing the playback mode, setting up again or removing this Apple Watch happens in Listenify Connect on your iPhone.")
                    .font(.system(.caption2, design: .rounded))
                    .foregroundStyle(LWPalette.secondaryText)
            }

            Section {
                HStack {
                    Text("On This Watch")
                        .font(.system(.caption, design: .rounded))
                    Spacer(minLength: 0)
                    Text(LWFormat.bytes(app.capabilities.availableStorageBytes))
                        .font(.system(.caption, design: .rounded).monospacedDigit())
                        .foregroundStyle(LWPalette.secondaryText)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Free space on this Apple Watch: \(LWFormat.bytes(app.capabilities.availableStorageBytes))")

                HStack {
                    Text("Listenify build")
                        .font(.system(.caption, design: .rounded))
                    Spacer(minLength: 0)
                    Text(app.deviceInfo.map { "\($0.appVersion) (\($0.buildNumber))" } ?? "Unknown")
                        .font(.system(.caption, design: .rounded))
                        .foregroundStyle(LWPalette.secondaryText)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .listStyle(.carousel)
        .navigationTitle("Devices")
    }

    private func statusRow(title: String, value: String, isGood: Bool) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(.caption, design: .rounded))
            Spacer(minLength: 0)
            Circle()
                .fill(isGood ? LWPalette.accent : LWPalette.secondaryText)
                .frame(width: 6, height: 6)
            Text(value)
                .font(.system(.caption, design: .rounded))
                .foregroundStyle(LWPalette.secondaryText)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title): \(value)")
    }

    private var playbackModeTitle: String {
        switch app.playback.snapshot?.playbackMode ?? .companion {
        case .companion: return "Companion"
        case .independent: return "Independent"
        case .automatic: return "Automatic"
        }
    }
}
