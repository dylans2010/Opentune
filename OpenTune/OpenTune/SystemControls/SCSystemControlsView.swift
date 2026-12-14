import SwiftUI

struct SCSystemControlsView: View {
    private let categories = ["Playback", "DJ & Intelligence", "Library", "Audio & Listening", "Navigation"]

    var body: some View {
        List {
            availabilitySection
            actionButtonSection
            controlCenterSection
            lockScreenSection
            configurableControlsSection
            availableControlsSection
            instructionsSection
        }
        .navigationTitle("System Controls")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var availabilitySection: some View {
        Section {
            if SCSystemControlsManager.shared.isRuntimeAvailable {
                Label("System Controls are available", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(AppTheme.accent)
                Text("Controls execute through Listenify's real playback, library, DJ, radio and audio subsystems. If a feature is disabled or unavailable, the control reports that failure instead of pretending it worked.")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.subtle)
            } else {
                Label("System Controls are unavailable", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text("Native controls require iOS 27 and the System Controls and Siri & App Intents feature flags. iOS 27 is required so a control can execute in Listenify's main app process instead of the widget extension's separate sandbox.")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.subtle)
            }
        } header: {
            Text("Status")
        }
    }

    private var actionButtonSection: some View {
        Section {
            Label("Configurable actions", systemImage: "button.programmable")
            Text("Add Listenify Action in the Action Button control picker, then choose the action it performs. Dedicated controls can target a playlist, artist, album, DJ mode, Internet Radio station, sleep duration, playback mode or audio effect.")
                .font(.footnote)
                .foregroundStyle(AppTheme.subtle)
        } header: {
            Text("Action Button")
        } footer: {
            Text("Playback and listening actions run in the background when the system allows it. Navigation actions open Listenify because changing the visible screen legitimately requires the app in the foreground.")
        }
    }

    private var controlCenterSection: some View {
        Section {
            Label("Native Control Center controls", systemImage: "switch.2")
            Text("Listenify provides play/pause, next, previous, shuffle, Clean Music, Sing and AutoMix toggles plus configurable buttons. They appear in Apple's controls gallery after this version is installed.")
                .font(.footnote)
                .foregroundStyle(AppTheme.subtle)
        } header: {
            Text("Control Center")
        } footer: {
            Text("Listenify cannot place a control in Control Center automatically. Use Apple's Control Center editor to add and arrange controls.")
        }
    }

    private var lockScreenSection: some View {
        Section {
            Label("Lock Screen controls", systemImage: "lock.rectangle")
            Text("The same native controls can be added below the Lock Screen clock or to the bottom control slots on supported iPhones. Playback controls do not replace Apple's Now Playing controls; they coexist with them.")
                .font(.footnote)
                .foregroundStyle(AppTheme.subtle)
        } header: {
            Text("Lock Screen Controls")
        } footer: {
            Text("Navigation controls require device authentication. Playback controls never bypass Lock Screen authentication or take over the system media player.")
        }
    }

    private var configurableControlsSection: some View {
        Section("Configurable Controls") {
            configurableRow("Listenify Action", detail: "Any playback, DJ, library, audio or listening action.", icon: "bolt.fill")
            configurableRow("Open Listenify", detail: "Now Playing, Lyrics, Search, Library, Downloads, Queue, Statistics or DJ.", icon: "arrow.up.forward.app")
            configurableRow("Playlist Control", detail: "Play or shuffle a playlist, or add the current song to it.", icon: "music.note.list")
            configurableRow("Play Artist", detail: "Starts a selected artist.", icon: "music.microphone")
            configurableRow("Play Album", detail: "Starts a selected album.", icon: "square.stack")
            configurableRow("Start DJ", detail: "Starts DJ in the selected mode.", icon: "dot.radiowaves.left.and.right")
            configurableRow("Internet Radio", detail: "Starts a selected favorite or recent station.", icon: "antenna.radiowaves.left.and.right")
            configurableRow("Sleep Timer", detail: "Starts a selected sleep duration or end-of-song timer.", icon: "moon.zzz.fill")
            configurableRow("Audio Effect", detail: "Toggles a supported real audio effect.", icon: "slider.vertical.3")
            configurableRow("Playback Mode", detail: "Applies shuffle, repeat or Intelligent Shuffle.", icon: "shuffle")
        }
    }

    private var availableControlsSection: some View {
        ForEach(categories, id: \.self) { category in
            Section(category) {
                ForEach(SCControlRegistry.descriptors.filter { $0.category == category }, id: \.action) { descriptor in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: descriptor.systemImage)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(SCFeatureAvailabilityManager.isAvailable(descriptor.action) ? AppTheme.accent : AppTheme.subtle)
                            .frame(width: 25)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(descriptor.title)
                            Text(descriptor.subtitle)
                                .font(.caption)
                                .foregroundStyle(AppTheme.subtle)
                        }
                        Spacer(minLength: 8)
                        if !SCFeatureAvailabilityManager.isAvailable(descriptor.action) {
                            Text("Unavailable")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.orange)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private var instructionsSection: some View {
        Section {
            instruction(1, "Install and open Listenify once so it can publish the real playlist, artist, album and radio choices.")
            instruction(2, "On an iPhone with an Action Button, open Settings → Action Button, choose Control, then choose a Listenify control.")
            instruction(3, "For Control Center, swipe down, touch and hold the background, tap Add a Control, then choose Listenify.")
            instruction(4, "For the Lock Screen, touch and hold the wallpaper, customize the Lock Screen, then add Listenify controls to the supported slots.")
            instruction(5, "Configure playlist, artist, album, DJ, radio, timer, playback-mode or audio-effect controls by touching and holding the control while editing that system surface.")
            NavigationLink(value: SettingsDestination.siri) {
                Label("Siri & Apple Intelligence", systemImage: "waveform")
            }
        } header: {
            Text("Configuration Instructions")
        } footer: {
            Text("Control placement is owned by iOS. Listenify intentionally does not show fake installation buttons or attempt to modify Control Center, the Action Button or the Lock Screen directly.")
        }
    }

    private func configurableRow(_ title: LocalizedStringKey, detail: LocalizedStringKey, icon: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(AppTheme.accent)
                .frame(width: 25)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(AppTheme.subtle)
            }
        }
        .padding(.vertical, 2)
    }

    private func instruction(_ number: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)")
                .font(.caption.weight(.bold))
                .foregroundStyle(AppTheme.accent)
                .frame(width: 22, height: 22)
                .background(AppTheme.accent.opacity(0.14), in: Circle())
            Text(text)
                .font(.footnote)
        }
    }
}
