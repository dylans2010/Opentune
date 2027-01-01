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
                Text("Changing the playback mode, setting up again or removing this Apple Watch happens in Devices on your iPhone.")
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
        switch app.playback.playbackMode {
        case .companion: return "Companion"
        case .independent: return "Independent"
        case .automatic: return "Automatic"
        }
    }
}

/// Watch face gallery: 16 color looks x 15 Listenify screens = 240 faces.
/// Picking one styles the complication, the app accent and the default screen.
struct LWWatchFacesView: View {
    @EnvironmentObject private var app: LWAppCoordinator

    private let columns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                setupCard

                Text("Color")
                    .font(.system(.footnote, design: .rounded).weight(.bold))
                    .foregroundStyle(.white)
                colorPicker

                HStack {
                    Text("Faces")
                        .font(.system(.footnote, design: .rounded).weight(.bold))
                        .foregroundStyle(.white)
                    Spacer(minLength: 0)
                    Text(app.watchFaceLook.title)
                        .font(.system(.caption2, design: .rounded))
                        .foregroundStyle(LWPalette.secondaryText)
                }

                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(LWWatchFaceCatalog.presets(for: app.watchFaceLook)) { preset in
                        faceButton(preset)
                    }
                }
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 8)
        }
        .navigationTitle("Watch Faces")
    }

    private var setupCard: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label("Set it up on your watch", systemImage: "applewatch")
                .font(.system(.caption, design: .rounded).weight(.semibold))
                .foregroundStyle(.white)
            Text("1. Pick a color and a face below.\n2. Touch and hold your watch face, then tap Edit.\n3. Tap Complications, then choose Listenify.\n4. Choose Follow Watch Face. It now uses this face.")
                .font(.system(.caption2, design: .rounded))
                .foregroundStyle(LWPalette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(LWPalette.card))
    }

    private var colorPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(LWWatchFaceCatalog.selectableLooks) { look in
                    let selected = app.watchFaceLook == look
                    Button {
                        LWHaptics.tap()
                        app.setWatchFace(display: app.watchFaceDisplay, look: look)
                    } label: {
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .fill(LinearGradient(colors: look.gradientColors, startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 54, height: 54)
                            .overlay {
                                Image(systemName: selected ? "checkmark" : "circle.fill")
                                    .font(.system(size: selected ? 15 : 5, weight: .bold))
                                    .foregroundStyle(.white.opacity(selected ? 1 : 0.55))
                            }
                            .overlay(
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .stroke(Color.white, lineWidth: selected ? 2.5 : 0)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(look.title)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func faceButton(_ preset: LWWatchFacePreset) -> some View {
        let selected = app.watchFacePresetID == preset.id
        return Button {
            LWHaptics.tap()
            app.setWatchFace(display: preset.display, look: preset.look)
        } label: {
            VStack(spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: preset.symbol)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 4)
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
                Text(preset.name)
                    .font(.system(.caption2, design: .rounded).weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.7)
                Text(preset.display.title)
                    .font(.system(size: 9, design: .rounded))
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .padding(.horizontal, 6)
            .background(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(LinearGradient(colors: preset.look.gradientColors, startPoint: .topLeading, endPoint: .bottomTrailing))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .stroke(Color.white, lineWidth: selected ? 2.5 : 0)
            )
            .contentShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(preset.detail)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
