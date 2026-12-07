import OpenTuneCore
import SwiftUI

/// Smart Shuffle preferences on macOS. It edits the same synchronized document
/// as iOS, so a change here is the listener's account-level choice.
struct MacSmartShuffleSettingsTab: View {
    @ObservedObject private var controller = MacSmartShuffleController.shared
    @State private var confirmReset = false

    private var preferences: SmartShufflePreferences { controller.preferences }

    var body: some View {
        Form {
            Section("Sources") {
                Toggle("Allow related music from outside this list", isOn: binding(\.allowExternalDiscovery))
                Toggle("Keep playlist shuffles inside the playlist", isOn: binding(\.playlistOnly))
                Toggle("Only use downloaded music", isOn: binding(\.offlineOnly))
            }

            Section("Discovery") {
                slider("Discovery", keyPath: \.discovery)
                slider("Rediscovery", keyPath: \.rediscovery)
            }

            Section("Variety") {
                Stepper("Artist variety: \(preferences.artistDiversity)", value: binding(\.artistDiversity), in: 1...4)
                Stepper("Genre variety: \(preferences.genreDiversity)", value: binding(\.genreDiversity), in: 1...4)
            }

            Section("Repetition") {
                slider("Repetition cooldown", keyPath: \.repetitionWindow, scale: 72)
                Toggle("Avoid recently played songs", isOn: binding(\.avoidRecentlyPlayed))
            }

            Section("Session") {
                slider("Transition compatibility", keyPath: \.transitionCompatibility)
                slider("Session adaptation", keyPath: \.sessionAdaptation)
            }

            Section("Content") {
                Toggle("Allow explicit songs", isOn: binding(\.allowExplicit))
            }

            Section {
                Button("Reset Smart Shuffle Settings", role: .destructive) { confirmReset = true }
            }
        }
        .formStyle(.grouped)
        .alert("Reset Smart Shuffle Settings?", isPresented: $confirmReset) {
            Button("Reset", role: .destructive) { controller.resetPreferences() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Discovery, variety, repetition and session preferences return to their defaults. Your listening history and Music Memory are not changed.")
        }    }

    private func slider(_ title: LocalizedStringKey, keyPath: WritableKeyPath<SmartShufflePreferences, Double>, scale: Double = 1) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Slider(value: Binding(
                get: { preferences[keyPath: keyPath] / scale },
                set: { newValue in
                    var copy = preferences
                    copy[keyPath: keyPath] = newValue * scale
                    controller.updatePreferences(copy)
                }
            ), in: 0...1) {
                Text(title)
            }
            Text("\(Int((preferences[keyPath: keyPath] / scale * 100).rounded()))%")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    private func binding(_ keyPath: WritableKeyPath<SmartShufflePreferences, Bool>) -> Binding<Bool> {
        Binding(
            get: { preferences[keyPath: keyPath] },
            set: { newValue in
                var copy = preferences
                copy[keyPath: keyPath] = newValue
                controller.updatePreferences(copy)
            }
        )
    }

    private func binding(_ keyPath: WritableKeyPath<SmartShufflePreferences, Int>) -> Binding<Int> {
        Binding(
            get: { preferences[keyPath: keyPath] },
            set: { newValue in
                var copy = preferences
                copy[keyPath: keyPath] = newValue
                controller.updatePreferences(copy)
            }
        )
    }
}
