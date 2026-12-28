import SwiftUI

struct LWDJView: View {
    @EnvironmentObject private var app: LWAppCoordinator

    @AppStorage("lcw.djFrequency") private var frequency = "balanced"

    private let frequencies: [(id: String, title: String)] = [
        ("off", "Off"),
        ("minimal", "Minimal"),
        ("balanced", "Balanced"),
        ("frequent", "Frequent"),
    ]

    var body: some View {
        List {
            Section {
                HStack(spacing: 8) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 16))
                        .foregroundStyle(isDJOn ? LWPalette.accent : LWPalette.secondaryText)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("DJ")
                            .font(.system(.body, design: .rounded).weight(.semibold))
                        LWStatusDot(isOn: isDJOn, onLabel: "On", offLabel: "Off")
                    }
                    Spacer(minLength: 0)
                }
                .listRowBackground(Color.clear)

                Button {
                    LWHaptics.tap()
                    app.send(command: .setDJ(!isDJOn))
                } label: {
                    Text(isDJOn ? "Turn Off DJ" : "Turn On DJ")
                        .font(.system(.body, design: .rounded).weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(isDJOn ? LWPalette.card : LWPalette.accent)
                .foregroundStyle(isDJOn ? LWPalette.primaryText : .black)
                .disabled(app.playback.isIndependent)
                .listRowBackground(Color.clear)
                .accessibilityLabel(isDJOn ? "Turn off the DJ" : "Turn on the DJ")
            } header: {
                if app.playback.isIndependent {
                    Text("DJ unavailable")
                }
            } footer: {
                Text(app.playback.isIndependent
                     ? "The DJ runs on your iPhone and can't take over playback while this Apple Watch is playing music itself."
                     : (isDJOn
                        ? "The DJ is choosing and introducing songs on your iPhone."
                        : "The DJ is not running."))
                    .font(.system(.caption2, design: .rounded))
                    .foregroundStyle(LWPalette.secondaryText)
            }

            Section {
                ForEach(frequencies, id: \.id) { option in
                    Button {
                        LWHaptics.tap()
                        frequency = option.id
                    } label: {
                        HStack {
                            Text(option.title)
                                .font(.system(.footnote, design: .rounded))
                            Spacer(minLength: 0)
                            if frequency == option.id {
                                Image(systemName: "checkmark")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(LWPalette.accent)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("DJ frequency \(option.title)")
                    .accessibilityAddTraits(frequency == option.id ? .isSelected : [])
                }
            } header: {
                Text("How often the DJ speaks")
            } footer: {
                Text("Saved on this Apple Watch. The DJ chooses songs on your iPhone.")
                    .font(.system(.caption2, design: .rounded))
                    .foregroundStyle(LWPalette.secondaryText)
            }

            Section {
                HStack {
                    Text("Smart Shuffle")
                        .font(.system(.footnote, design: .rounded))
                    Spacer(minLength: 0)
                    LWStatusDot(isOn: isSmartShuffleOn, onLabel: "On", offLabel: "Off")
                }
                .accessibilityElement(children: .combine)
            } footer: {
                Text("Change Smart Shuffle in Shuffle options on your iPhone.")
                    .font(.system(.caption2, design: .rounded))
                    .foregroundStyle(LWPalette.secondaryText)
            }

            if let next = app.playback.queue?.upcoming.first {
                Section {
                    HStack(spacing: 8) {
                        LWArtworkView(artworkID: next.artworkID, size: 30, cornerRadius: 6)
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Up Next")
                                .font(.system(.caption2, design: .rounded))
                                .foregroundStyle(LWPalette.secondaryText)
                            Text(next.title)
                                .font(.system(.footnote, design: .rounded).weight(.medium))
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Button {
                            app.playback.next()
                        } label: {
                            Image(systemName: "forward.fill")
                                .font(.caption)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Skip to the next song")
                    }
                }
            }
        }
        .listStyle(.carousel)
        .navigationTitle("DJ")
    }

    private var isDJOn: Bool { app.playback.snapshot?.djEnabled == true }

    private var isSmartShuffleOn: Bool { app.playback.snapshot?.smartShuffleEnabled == true }
}
