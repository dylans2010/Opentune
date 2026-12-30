import OpenTuneCore
import SwiftUI

struct PlaybackSettingsView: View {
    @EnvironmentObject private var player: Player

    @AppStorage("player.defaultSleepMinutes") private var defaultSleepMinutes = 0

    @State private var showingResetConfirmation = false
    @State private var showingCrossfade = false

    var body: some View {
        Form {
            Section {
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
                        Label("AutoMix", systemImage: "arrow.triangle.merge")
                    }
                }
                .disabled(crossfadeOnlyOn)
                Button {
                    showingCrossfade = true
                } label: {
                    LabeledContent {
                        Text(player.transitionProfile.crossfades
                            ? String(format: String(localized: "%.1f s"), player.transitionProfile.crossfadeDuration)
                            : String(localized: "Off"))
                            .foregroundStyle(AppTheme.subtle)
                            .lineLimit(1)
                    } label: {
                        Label("Crossfade", systemImage: "waveform.path")
                    }
                }
                .foregroundStyle(AppTheme.primaryText)
                .disabled(autoMixOnlyOn)
            } header: {
                Text("Transitions")
            } footer: {
                Text("Crossfade, overlap, fade curves, gapless playback and per-song transitions. Crossfade and AutoMix can't run at the same time.")
            }
            .sheet(isPresented: $showingCrossfade) {
                CrossfadeSheet()
            }

            Section("Features") {
                if FeatureFlags.isEnabled(FeatureFlags.musicCleanMode) {
                    NavigationLink(value: SettingsDestination.cleanMusic) {
                        FeatureTitleLabel("Clean Music", systemImage: "waveform.badge.checkmark", flag: FeatureFlags.musicCleanMode)
                    }
                }
                if FeatureFlags.isEnabled(FeatureFlags.smartShuffle) {
                    NavigationLink(value: SettingsDestination.smartShuffle) {
                        FeatureTitleLabel("Smart Shuffle", systemImage: "shuffle", flag: FeatureFlags.smartShuffle)
                    }
                }
                NavigationLink(value: SettingsDestination.audioExperience) {
                    FeatureTitleLabel("Audio Experience", systemImage: "waveform.and.mic", flag: FeatureFlags.audioExperienceService)
                }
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

                Picker(selection: $player.wifiOnlyQuality) {
                    Text("Auto").tag("auto")
                    Text("High").tag("high")
                    Text("Medium").tag("medium")
                    Text("Low").tag("low")
                } label: {
                    Label("Wi-Fi quality", systemImage: "wifi")
                }

                Picker(selection: $player.cellularQuality) {
                    Text("Auto").tag("auto")
                    Text("High").tag("high")
                    Text("Medium").tag("medium")
                    Text("Low").tag("low")
                } label: {
                    Label("Cellular quality", systemImage: "antenna.radiowaves.left.and.right")
                }
            }

            Section {
                Toggle(isOn: $player.losslessAudio) {
                    Label("Lossless audio", internalSymbol: .lossless)
                }
                LabeledContent("Status", value: player.losslessStatus)

                Toggle(isOn: $player.dolbyAtmosEnabled) {
                    Label("Dolby Atmos", internalSymbol: .dolby)
                }
                LabeledContent("Status", value: player.dolbyAtmosStatus)

                Toggle(isOn: $player.spatialAudioEnabled) {
                    Label("Spatial Audio", internalSymbol: .spatial)
                }
                LabeledContent("Status", value: player.spatialAudioStatus)

                Picker(selection: $player.audioLevel) {
                    ForEach(AudioLevel.allCases) { level in
                        Text(level.title).tag(level)
                    }
                } label: {
                    Label("Audio Level", systemImage: "speaker.wave.3.fill")
                }
                if player.audioLevel == .ultraLoud {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("UltraLoud is on")
                                .font(.subheadline.weight(.semibold))
                            Text("Listening this loud for long can damage your hearing. Turn the volume down or take breaks.")
                                .font(.caption)
                                .foregroundStyle(AppTheme.subtle)
                        }
                    } icon: {
                        Image(internalSymbol: .hearingWarning)
                            .symbolRenderingMode(.multicolor)
                            .foregroundStyle(.orange)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("playback-ultraloud-warning")
                }
                LabeledContent("Status", value: player.audioLevelStatus)
                Text(player.audioLevel.summary)
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
            } header: {
                Text("Sound Quality")
            } footer: {
                Text("Lossless and Dolby Atmos show active only when the source has them. Audio Level is capped by the system volume.")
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
                Text("Resets everything that shapes the sound: audio level, EQ and effects, normalization, Audio Experience, per-output EQ assignments, Sing, section repeat, spatial audio, speed and sound quality. AutoMix, downloads and saved EQ presets are kept.")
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
            Text("Every sound setting, including Audio Experience, returns to its default. AutoMix and downloads are kept.")
        }
        .navigationTitle("Playback")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func resetPlayback() {
        player.resetPlaybackDefaults()
        defaultSleepMinutes = 0
        Haptics.notification(.success)
    }

    private var autoMixOnlyOn: Bool {
        player.transitionProfile.automatic && !player.transitionProfile.crossfades
    }

    private var crossfadeOnlyOn: Bool {
        player.transitionProfile.crossfades && !player.transitionProfile.automatic
    }

    private var transitionSummary: String {
        let profile = player.transitionProfile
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
