import SwiftUI

struct LWRadioView: View {
    @EnvironmentObject private var app: LWAppCoordinator

    var body: some View {
        List {
            Section {
                VStack(spacing: 6) {
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .font(.system(size: 26))
                        .foregroundStyle(LWPalette.secondaryText)
                    Text("Radio Plays on Your iPhone")
                        .font(.system(.body, design: .rounded).weight(.semibold))
                        .multilineTextAlignment(.center)
                    Text("Listenify does not stream radio on the Apple Watch. Pick a station on your iPhone and control it here.")
                        .font(.system(.caption2, design: .rounded))
                        .foregroundStyle(LWPalette.secondaryText)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .listRowBackground(Color.clear)
            }

            Section {
                HStack {
                    Text("Radio on iPhone")
                        .font(.system(.footnote, design: .rounded))
                    Spacer(minLength: 0)
                    LWStatusDot(isOn: app.isReachable, onLabel: "Connected", offLabel: "Not connected")
                }
                .accessibilityElement(children: .combine)

                HStack {
                    Text("Radio ability")
                        .font(.system(.footnote, design: .rounded))
                    Spacer(minLength: 0)
                    Text(app.capabilities.supportsRadio ? "Reported available" : "Not reported")
                        .font(.system(.caption2, design: .rounded))
                        .foregroundStyle(LWPalette.secondaryText)
                }
                .accessibilityElement(children: .combine)
            } footer: {
                Text("The watch reports what the iPhone says. It never shows a station that the iPhone has not confirmed.")
                    .font(.system(.caption2, design: .rounded))
                    .foregroundStyle(LWPalette.secondaryText)
            }

            if let track = app.playback.snapshot?.track {
                Section("Playing Now") {
                    LWTrackRow(track: track)
                }
            }

            Section {
                LWPrimaryButton(title: "Refresh Connection", systemImage: "arrow.clockwise") {
                    app.refreshConnection()
                }
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.carousel)
        .navigationTitle("Radio")
    }
}
