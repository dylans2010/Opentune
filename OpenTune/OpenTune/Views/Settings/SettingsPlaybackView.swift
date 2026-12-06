import OpenTuneCore
import SwiftUI

struct PlaybackSettingsView: View {
    @EnvironmentObject private var player: Player

    @AppStorage("player.background") private var playerBackground = "artwork"
    @AppStorage("player.defaultSleepMinutes") private var defaultSleepMinutes = 0

    @State private var showingResetConfirmation = false

    var body: some View {
        Form {
            Section("Player") {
                Picker("Player background", selection: $playerBackground) {
                    Text("Artwork blur").tag("artwork")
                    Text("Gradient").tag("gradient")
                }

                Toggle("Autoplay similar songs", isOn: $player.autoplay)

                Picker(selection: $player.afterPlaylistMode) {
                    Text("Recommended").tag(AfterPlaylistMode.recommended)
                    Text("Repeat").tag(AfterPlaylistMode.repeatPlaylist)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("After Playlist")
                        Text("Choose what gets played after a playlist is finished.")
                            .font(.caption)
                            .foregroundStyle(AppTheme.subtle)
                    }
                }
            }

            Section {
                NavigationLink(value: SettingsDestination.transitionStudio) {
                    LabeledContent {
                        Text(transitionSummary)
                            .foregroundStyle(AppTheme.subtle)
                            .lineLimit(1)
                    } label: {
                        Label("Transition Studio", systemImage: "arrow.triangle.merge")
                    }
                }
            } header: {
                Text("Transitions")
            } footer: {
                Text("Crossfade, overlap, fade curves, gapless playback and per-song transitions.")
            }

            IntelligentVolumeSection()

            Section {
                Picker("Default sleep timer", selection: $defaultSleepMinutes) {
                    Text("Off").tag(0)
                    Text("15 minutes").tag(15)
                    Text("30 minutes").tag(30)
                    Text("45 minutes").tag(45)
                    Text("60 minutes").tag(60)
                }

                Picker("Sleep timer fade-out", selection: $player.sleepFadeSeconds) {
                    ForEach(SleepFade.choices, id: \.self) { seconds in
                        Text(seconds == 0 ? String(localized: "None") : String(localized: "\(seconds) seconds")).tag(seconds)
                    }
                }
            } header: {
                Text("Sleep Timer")
            } footer: {
                Text("The default timer starts with a new listening session; you can still set a one-off timer from Now Playing.")
            }

            Section("Audio") {
                NavigationLink(value: SettingsDestination.audioEffects) {
                    Label("Equalizer & Audio Effects", systemImage: "slider.vertical.3")
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Playback speed")
                        Spacer()
                        Text(String(format: "%.2gx", player.speed))
                            .foregroundStyle(AppTheme.subtle)
                            .monospacedDigit()
                    }
                    Slider(value: $player.speed, in: 0.5...2.0, step: 0.05)
                        .accessibilityLabel("Playback speed")
                        .accessibilityValue(Text(String(format: "%.2gx", player.speed)))
                }

                Toggle("Keep pitch when changing speed", isOn: $player.keepPitch)

                Picker("Wi-Fi quality", selection: $player.wifiOnlyQuality) {
                    Text("Auto").tag("auto")
                    Text("High").tag("high")
                    Text("Medium").tag("medium")
                    Text("Low").tag("low")
                }

                Picker("Cellular quality", selection: $player.cellularQuality) {
                    Text("Auto").tag("auto")
                    Text("High").tag("high")
                    Text("Medium").tag("medium")
                    Text("Low").tag("low")
                }
            }

            Section {
                Toggle("Lossless audio", isOn: $player.losslessAudio)
                LabeledContent("Status", value: player.losslessStatus)

                Toggle("Dolby Atmos", isOn: $player.dolbyAtmosEnabled)
                LabeledContent("Status", value: player.dolbyAtmosStatus)

                Toggle("Spatial Audio", isOn: $player.spatialAudioEnabled)
                LabeledContent("Status", value: player.spatialAudioStatus)

                Picker("Audio Level", selection: $player.audioLevel) {
                    ForEach(AudioLevel.allCases) { level in
                        Text(level.title).tag(level)
                    }
                }
                LabeledContent("Status", value: player.audioLevelStatus)
                Text(player.audioLevel.summary)
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
            } header: {
                Text("Sound Quality")
            } footer: {
                Text("Lossless and Dolby Atmos are reported active only when the source really contains them. Spatial Audio uses HRTF binaural rendering for local files and the system spatial renderer for streams. Audio Level adds gain before a peak limiter so loudness rises without clipping.")
            }

            Section {
                Button("Reset Playback to Defaults", role: .destructive) {
                    Haptics.selection()
                    showingResetConfirmation = true
                }
                .accessibilityIdentifier("reset-playback-defaults")
            } header: {
                Text("Reset")
            } footer: {
                Text("Returns the player, audio effects, sound quality and sleep-timer settings to their defaults. Transition Studio profiles and your saved EQ presets are kept.")
            }
        }
        .confirmationDialog(
            "Reset all playback settings?",
            isPresented: $showingResetConfirmation,
            titleVisibility: .visible
        ) {
            Button("Reset to Defaults", role: .destructive) { resetPlayback() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Audio level, EQ and effects, normalization, speed, pitch, shuffle, repeat, autoplay, sound quality, Sing and sleep-timer settings return to their defaults. Transition Studio is not changed.")
        }
        .navigationTitle("Playback")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if playerBackground == "amoled" {
                playerBackground = "artwork"
            }
        }
    }

    private func resetPlayback() {
        player.resetPlaybackDefaults()
        playerBackground = "artwork"
        defaultSleepMinutes = 0
        Haptics.notification(.success)
    }

    private var transitionSummary: String {
        let profile = player.transitionProfile
        // Automatic is now the default: without this the summary reads "Gapless"
        // for the standard automatic profile (no stored crossfade length) and
        // never shows that automatic transitions are active.
        if profile.automatic {
            if profile.crossfades {
                return String(format: String(localized: "Automatic · %.1f s crossfade"), profile.crossfadeDuration)
            }
            return String(localized: "Automatic")
        }
        if profile.crossfades { return String(format: String(localized: "%.1f s crossfade"), profile.crossfadeDuration) }
        return profile.gapless ? String(localized: "Gapless") : String(localized: "Off")
    }
}
