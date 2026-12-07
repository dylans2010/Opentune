import OpenTuneCore
import SwiftUI

/// Account-level Smart Shuffle preferences. The Shuffle Mode sheet stays a
/// two-choice decision; the controls that need explaining live here.
struct SmartShuffleSettingsView: View {
    @ObservedObject private var controller = SmartShuffleController.shared
    @ObservedObject private var memory = MusicMemoryManager.shared
    @State private var confirmReset = false

    private var preferences: SmartShufflePreferences { controller.preferences }

    var body: some View {
        List {
            Section {
                if memory.snapshot.isEmpty {
                    Text("Smart Shuffle is still learning from your listening. Play, complete, skip and like songs and the queue will start reflecting your taste.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    LabeledContent("Songs played", value: "\(memory.snapshot.totalPlays)")
                    if !memory.snapshot.rankedArtists(limit: 3).isEmpty {
                        LabeledContent("Most played artists", value: memory.snapshot.rankedArtists(limit: 3).map(\.name).joined(separator: ", "))
                    }
                    if !memory.snapshot.rankedGenres(limit: 3).isEmpty {
                        LabeledContent("Most played genres", value: memory.snapshot.rankedGenres(limit: 3).map(\.name).joined(separator: ", "))
                    }
                    if memory.snapshot.livePlays >= SmartShuffleConfiguration.measuredDiscoveryMinimumPlays {
                        LabeledContent("New to you", value: "\(Int((memory.snapshot.discoveryRate * 100).rounded()))% of recent plays")
                    }
                }
            } header: {
                Text("Your Taste Profile")
            } footer: {
                Text("Learned only from your own listening history on this device. Nothing here is guessed or downloaded.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Allow related music from outside this list", isOn: binding(\.allowExternalDiscovery))
                    .disabled(preferences.offlineOnly)
                Text("Suggested songs join the playback queue only. Playlists are never changed.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("Keep playlist shuffles inside the playlist", isOn: binding(\.playlistOnly))
                Toggle("Only use downloaded music", isOn: binding(\.offlineOnly))
            } header: {
                Text("Sources")
            }

            Section {
                slider(
                    "Discovery",
                    value: binding(\.discovery),
                    detail: preferences.discovery < 0.34
                        ? "Leans toward songs and artists you already play."
                        : preferences.discovery > 0.66
                            ? "Leans toward music outside your usual rotation."
                            : "Balances favourites with unfamiliar music."
                )
                slider(
                    "Rediscovery",
                    value: binding(\.rediscovery),
                    detail: "Brings back music you played before but have not heard in a while."
                )
            } header: {
                Text("Discovery")
            }

            Section {
                Stepper(value: binding(\.artistDiversity), in: 1...4) {
                    LabeledContent("Artist variety", value: "\(preferences.artistDiversity)")
                }
                Stepper(value: binding(\.genreDiversity), in: 1...4) {
                    LabeledContent("Genre variety", value: "\(preferences.genreDiversity)")
                }
                Text("Higher values spread different artists and genres sooner in the queue.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Variety")
            }

            Section {
                slider(
                    "Repetition cooldown",
                    value: Binding(
                        get: { preferences.repetitionWindow / 72 },
                        set: { newValue in update { $0.repetitionWindow = newValue * 72 } }
                    ),
                    detail: repetitionDetail
                )
                Toggle("Avoid recently played songs", isOn: binding(\.avoidRecentlyPlayed))
            } header: {
                Text("Repetition")
            }

            Section {
                slider(
                    "Transition compatibility",
                    value: binding(\.transitionCompatibility),
                    detail: "Uses measured tempo, energy and loudness to keep the queue mixable. Unanalysed songs are never guessed."
                )
                slider(
                    "Session adaptation",
                    value: binding(\.sessionAdaptation),
                    detail: "Lets the current listening sitting adjust familiarity as you complete or skip songs."
                )
            } header: {
                Text("Session")
            }

            Section {
                Toggle("Allow explicit songs", isOn: binding(\.allowExplicit))
            } header: {
                Text("Content")
            } footer: {
                Text(controller.diagnosticsSummary)
            }

            Section {
                Button(role: .destructive) {
                    confirmReset = true
                } label: {
                    Text("Reset Smart Shuffle Settings")
                }
            }
        }
        .navigationTitle("Smart Shuffle")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Reset Smart Shuffle Settings?", isPresented: $confirmReset) {
            Button("Reset", role: .destructive) { controller.resetPreferences() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Discovery, variety, repetition and session preferences return to their defaults. Your listening history and Music Memory are not changed.")
        }
    }

    private var repetitionDetail: String {
        let hours = preferences.repetitionWindow
        if hours < 1 { return "No cooldown: a song may come back immediately." }
        return "A played or skipped song waits about \(Int(hours.rounded())) hours before it is favoured again."
    }

    private func slider(_ title: LocalizedStringKey, value: Binding<Double>, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Slider(value: value, in: 0...1) {
                Text(title)
            } minimumValueLabel: {
                Image(systemName: "minus").font(.caption2).foregroundStyle(.secondary)
            } maximumValueLabel: {
                Image(systemName: "plus").font(.caption2).foregroundStyle(.secondary)
            }
            .accessibilityLabel(Text(title))
            .accessibilityValue(Text("\(Int(value.wrappedValue * 100)) percent"))
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    private func update(_ mutate: (inout SmartShufflePreferences) -> Void) {
        var copy = preferences
        mutate(&copy)
        controller.updatePreferences(copy)
    }

    private func binding(_ keyPath: WritableKeyPath<SmartShufflePreferences, Bool>) -> Binding<Bool> {
        Binding(
            get: { preferences[keyPath: keyPath] },
            set: { newValue in update { $0[keyPath: keyPath] = newValue } }
        )
    }

    private func binding(_ keyPath: WritableKeyPath<SmartShufflePreferences, Double>) -> Binding<Double> {
        Binding(
            get: { preferences[keyPath: keyPath] },
            set: { newValue in update { $0[keyPath: keyPath] = newValue } }
        )
    }

    private func binding(_ keyPath: WritableKeyPath<SmartShufflePreferences, Int>) -> Binding<Int> {
        Binding(
            get: { preferences[keyPath: keyPath] },
            set: { newValue in update { $0[keyPath: keyPath] = newValue } }
        )
    }
}
