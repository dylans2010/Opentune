import OpenTuneCore
import SwiftUI

/// Voice preview: custom text, the default script, or a scripted scenario.
/// Playback goes through the single playback coordinator, so at most one
/// preview ever plays at a time — Play is disabled while another preview is
/// preparing, generating or speaking. The state shown is the coordinator's
/// real state, never a simulated one.
struct DJVoicePreviewView: View {
    @ObservedObject private var profileManager = DJVoiceProfileManager.shared
    @ObservedObject private var coordinator = DJVoicePlaybackCoordinator.shared
    @Environment(\.dismiss) private var dismiss

    @State private var text = ""
    @State private var scenario: PreviewScenario = .sessionIntro
    @State private var useScenario = false

    /// Previewable scenarios. `DJVoiceScriptGenerator.Context` is not
    /// `CaseIterable` (it has an associated-value case), so the picker runs
    /// on this local enum and maps to a context when playing.
    private enum PreviewScenario: String, CaseIterable {
        case sessionIntro, songIntro, artistDiscovery, favoriteSong, lateNight, energeticTransition, relaxedTransition, sessionSummary

        var title: String {
            switch self {
            case .sessionIntro: return "Session Intro"
            case .songIntro: return "Song Intro"
            case .artistDiscovery: return "Artist Discovery"
            case .favoriteSong: return "Favorite Song"
            case .lateNight: return "Late Night"
            case .energeticTransition: return "Energetic Transition"
            case .relaxedTransition: return "Relaxed Transition"
            case .sessionSummary: return "Session Summary"
            }
        }

        var context: DJVoiceScriptGenerator.Context {
            switch self {
            case .sessionIntro: return .sessionIntro
            case .songIntro: return .songIntro
            case .artistDiscovery: return .artistDiscovery
            case .favoriteSong: return .favoriteSong
            case .lateNight: return .lateNight
            case .energeticTransition: return .energeticTransition
            case .relaxedTransition: return .relaxedTransition
            case .sessionSummary: return .sessionSummary
            }
        }
    }

    private var scenarioScript: String {
        DJVoiceScriptGenerator.previewScript(for: scenario.context, profile: profileManager.activeProfile)
    }

    private var voiceName: String {
        let voiceId = profileManager.activeProfile.voiceId
        return DJVoiceCatalog.entry(for: voiceId)?.displayName ?? voiceId
    }

    private var isBusy: Bool {
        switch coordinator.voiceState {
        case .preparing, .generating, .speaking: return true
        default: return false
        }
    }

    private var stateText: String {
        switch coordinator.voiceState {
        case .idle: return "Idle"
        case .preparing: return "Preparing"
        case .generating: return "Generating"
        case .ready: return "Ready"
        case .speaking: return "Playing"
        case .paused: return "Paused"
        case .cancelled: return "Cancelled"
        case .failed: return "Failed"
        }
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: AppSpacing.sm) {
                    DJVoiceSpeakingIndicator()
                    VStack(alignment: .leading, spacing: 2) {
                        Text(voiceName)
                            .font(.headline)
                            .foregroundStyle(AppTheme.primaryText)
                            .lineLimit(1)
                        Text(stateText)
                            .font(.subheadline)
                            .foregroundStyle(AppTheme.subtle)
                            .accessibilityLabel("Preview state: \(stateText)")
                    }
                    Spacer(minLength: 0)
                    if coordinator.isMuted {
                        Label("Muted", systemImage: "speaker.slash.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.subtle)
                    }
                }
                if coordinator.voiceState == .failed {
                    Label("The preview could not be generated. Try again, or pick a different voice.", systemImage: "exclamationmark.triangle")
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.destructive)
                }
            }

            Section("Script") {
                Toggle("Use a scripted scenario", isOn: $useScenario)
                if useScenario {
                    Picker("Scenario", selection: $scenario) {
                        ForEach(PreviewScenario.allCases, id: \.self) { scenario in
                            Text(scenario.title).tag(scenario)
                        }
                    }
                    .pickerStyle(.menu)
                    Text(scenarioScript)
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.subtle)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel("Scenario script: \(scenarioScript)")
                } else {
                    TextField("What should the DJ say?", text: $text, axis: .vertical)
                        .lineLimit(3...8)
                        .accessibilityLabel("Preview text")
                    Button("Use Default Script") {
                        text = DJVoiceScriptGenerator.defaultPreviewScript(language: profileManager.activeProfile.language)
                    }
                    .disabled(text == DJVoiceScriptGenerator.defaultPreviewScript(language: profileManager.activeProfile.language))
                }
            } footer: {
                Text(useScenario ? "The scenario writes its own script from your library and the session." : "Preview speaks with the active profile's voice.")
            }

            Section {
                HStack(spacing: AppSpacing.sm) {
                    if coordinator.voiceState == .speaking || coordinator.voiceState == .generating || coordinator.voiceState == .preparing {
                        Button {
                            coordinator.stopPreview()
                        } label: {
                            Label("Stop", systemImage: "stop.fill")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                    } else if coordinator.voiceState == .paused {
                        Button {
                            coordinator.resumePreview()
                        } label: {
                            Label("Resume", systemImage: "play.fill")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                        Button {
                            Task { await coordinator.replayPreview() }
                        } label: {
                            Label("Replay", systemImage: "arrow.counterclockwise")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                    } else {
                        Button {
                            play()
                        } label: {
                            Label("Play Preview", systemImage: "play.fill")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                        .disabled(playDisabled)
                        Button {
                            Task { await coordinator.replayPreview() }
                        } label: {
                            Label("Replay", systemImage: "arrow.counterclockwise")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .disabled(coordinator.voiceState != .ready)
                    }
                }

                HStack(spacing: AppSpacing.sm) {
                    Button {
                        if coordinator.voiceState == .speaking { coordinator.pausePreview() }
                    } label: {
                        Label("Pause", systemImage: "pause.fill")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .disabled(coordinator.voiceState != .speaking)

                    Button {
                        coordinator.setMuted(!coordinator.isMuted)
                    } label: {
                        Label(coordinator.isMuted ? "Unmute" : "Mute", systemImage: coordinator.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .accessibilityLabel(coordinator.isMuted ? "Unmute preview" : "Mute preview")
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Preview Voice")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Done") { dismiss() }
            }
        }
        .onAppear {
            if text.isEmpty { text = DJVoiceScriptGenerator.defaultPreviewScript(language: profileManager.activeProfile.language) }
        }
        .onDisappear {
            coordinator.stopPreview()
        }
    }

    private var playDisabled: Bool {
        if useScenario { return isBusy }
        return isBusy || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func play() {
        if useScenario {
            Task { await coordinator.playPreviewScenario(scenario.context) }
        } else {
            Task { await coordinator.preview(text: text) }
        }
    }
}
