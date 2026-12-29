import SwiftUI
import UIKit

/// The Music Haptics page content. Bound to the real `MusicHapticsManager`:
/// every control changes what the engine plays immediately.
struct HapticsSettingsSection: View {
    @ObservedObject var haptics: MusicHapticsManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var showsLearnMore = false
    @State private var intensityPulses: [MusicHapticsStrength: Int] = [:]

    private let cardShape = RoundedRectangle(cornerRadius: 24, style: .continuous)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                masterSection
                playSampleSection
                customizeSection
                intensitySection
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, 36)
        }
        .background(AppTheme.background.ignoresSafeArea())
        .sheet(isPresented: $showsLearnMore) {
            MusicHapticsLearnMoreView()
        }
    }

    // MARK: Master toggle

    private var masterSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Text("Music Haptics")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(AppTheme.primaryText)
                Spacer(minLength: 8)
                Toggle("Music Haptics", isOn: $haptics.isEnabled)
                    .labelsHidden()
                    .disabled(!haptics.isSupported)
                    .accessibilityIdentifier("music-haptics-toggle")
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .background(cardShape.fill(AppTheme.secondaryBackground))

            Text("When available, Music Haptics provides haptic feedback for supported songs.")
                .font(.subheadline)
                .foregroundStyle(AppTheme.subtle)

            Button {
                Haptics.selection()
                showsLearnMore = true
            } label: {
                Text("Learn more...")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(AppTheme.textAccent)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Explains how Listenify plays haptics for supported songs")

            statusLine
        }
        .padding(.horizontal, 4)
    }

    @ViewBuilder
    private var statusLine: some View {
        if !haptics.isSupported {
            Label("This device doesn't support haptics.", systemImage: "apple.haptics.and.exclamationmark.triangle")
                .font(.footnote)
                .foregroundStyle(AppTheme.subtle)
        } else if haptics.isEnabled {
            switch haptics.activeMode {
            case .system:
                Label("Playing Apple's haptic track for this song.", systemImage: "apple.haptics.and.music.note")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.subtle)
            case .audioReactive:
                Label(haptics.mixMode == .vocalsOnly ? "Tapping along with the vocals." : "Tapping along with this song.",
                      systemImage: "apple.haptics.and.music.note")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.subtle)
            case .none:
                Label(idleText, systemImage: idleSymbol)
                    .font(.footnote)
                    .foregroundStyle(AppTheme.subtle)
            }
        }
    }

    private var idleSymbol: String {
        switch haptics.unavailableReason {
        case .preparing, .nothingPlaying, .backgrounded, nil: return "apple.haptics.and.music.note"
        default: return "apple.haptics.and.music.note.slash"
        }
    }

    private var idleText: String {
        switch haptics.unavailableReason {
        case .deviceUnsupported: return String(localized: "This device doesn't support haptics.")
        case .appDisabled: return String(localized: "Music Haptics is off.")
        case .nothingPlaying: return String(localized: "Play a song to feel it.")
        case .preparing: return String(localized: "Getting haptics ready for this song…")
        case .backgrounded: return String(localized: "Not ready yet — haptics start when Listenify returns to the foreground.")
        case .streamingOnCellular: return String(localized: "Streamed songs are analyzed on Wi-Fi. Download this song to feel it now.")
        case .noLocalAudio: return String(localized: "Download this song, or include streamed songs in Haptics settings.")
        case .analysisFailed: return String(localized: "This song's audio couldn't be analyzed.")
        case .noVocalsInSong: return String(localized: "No vocal-like melodies were found in this song. Try Full Mix.")
        case .systemSettingOff, .noISRCOnTrack, .noHapticTrackForRecording:
            return String(localized: "Listening for beats on this device; it will tap along when the song plays.")
        case nil: return String(localized: "Ready — starts when the song plays.")
        }
    }

    // MARK: Play Sample

    private var playSampleSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                Haptics.selection()
                haptics.toggleSample()
            } label: {
                HStack(spacing: 12) {
                    Group {
                        switch haptics.sampleState {
                        case .loading:
                            ProgressView()
                                .controlSize(.small)
                        case .playing:
                            Image(systemName: "stop.fill")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(AppTheme.textAccent)
                        default:
                            Image(systemName: "play.fill")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(AppTheme.textAccent)
                        }
                    }
                    .frame(width: 22)

                    Text(playSampleTitle)
                        .font(.body.weight(.medium))
                        .foregroundStyle(AppTheme.textAccent)

                    Spacer(minLength: 8)

                    if haptics.sampleState == .playing {
                        ProgressView(value: haptics.sampleProgress)
                            .progressViewStyle(.linear)
                            .tint(AppTheme.accent)
                            .frame(width: 64)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(cardShape.fill(AppTheme.secondaryBackground))
                .contentShape(cardShape)
            }
            .buttonStyle(.plain)
            .disabled(!haptics.isEnabled || !haptics.isSupported)
            .opacity(haptics.isEnabled && haptics.isSupported ? 1 : 0.45)
            .accessibilityLabel(playSampleTitle)
            .accessibilityValue(haptics.sampleState == .playing ? "\(Int(haptics.sampleProgress * 100)) percent" : "")
            .accessibilityIdentifier("music-haptics-play-sample")

            if haptics.sampleState == .playing {
                Text("\(MusicHapticsManager.sampleTitle) — \(MusicHapticsManager.sampleArtist). Your music resumes when the sample stops.")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.subtle)
                    .padding(.horizontal, 4)
            }
            if let message = haptics.sampleMessage, !message.isEmpty {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(AppTheme.subtle)
                    .padding(.horizontal, 4)
            }
        }
    }

    private var playSampleTitle: String {
        switch haptics.sampleState {
        case .loading: return String(localized: "Loading Sample…")
        case .playing: return String(localized: "Stop Sample")
        case .idle, .unavailable: return String(localized: "Play Sample")
        }
    }

    // MARK: Customize

    private var customizeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Customize")
            VStack(spacing: 0) {
                mixModeRow(.fullMix)
                Divider()
                    .overlay(AppTheme.subtle.opacity(0.22))
                    .padding(.leading, 18)
                mixModeRow(.vocalsOnly)
            }
            .background(cardShape.fill(AppTheme.secondaryBackground))
            .disabled(!haptics.isEnabled)
            .opacity(haptics.isEnabled ? 1 : 0.45)

            Text(haptics.mixMode.detail)
                .font(.footnote)
                .foregroundStyle(AppTheme.subtle)
                .padding(.horizontal, 4)

            if haptics.activeMode == .system {
                Text("This song is using Apple's haptic track. Full Mix and Vocals Only apply to Listenify's on-device haptics.")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.subtle)
                    .padding(.horizontal, 4)
            }
        }
        .padding(.horizontal, 4)
    }

    private func mixModeRow(_ mode: MusicHapticsMixMode) -> some View {
        let selected = haptics.mixMode == mode
        return Button {
            Haptics.selection()
            withAnimation(.snappy(duration: 0.22)) {
                haptics.mixMode = mode
            }
        } label: {
            HStack(spacing: 12) {
                Text(mode.title)
                    .font(.body)
                    .foregroundStyle(AppTheme.primaryText)
                Spacer(minLength: 8)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(AppTheme.accent)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(mode.title)
        .accessibilityHint(mode.detail)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("music-haptics-mode-\(mode.rawValue)")
    }

    // MARK: Intensity

    private var intensitySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Intensity")
            HStack(spacing: 12) {
                ForEach(MusicHapticsStrength.allCases) { value in
                    MusicHapticsIntensityTile(
                        value: value,
                        isSelected: haptics.strength == value,
                        isEnabled: haptics.isEnabled && haptics.isSupported,
                        reduceMotion: reduceMotion,
                        pulse: intensityPulses[value] ?? 0
                    ) {
                        haptics.previewIntensity(value)
                        intensityPulses[value, default: 0] += 1
                    }
                }
            }
            .opacity(haptics.isEnabled && haptics.isSupported ? 1 : 0.45)

            if !haptics.isSupported {
                Text("Intensity previews need an iPhone with a Taptic Engine.")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.subtle)
                    .padding(.horizontal, 4)
            }
        }
        .padding(.horizontal, 4)
    }

    private func sectionTitle(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.title3.weight(.semibold))
            .foregroundStyle(AppTheme.primaryText)
    }
}

// MARK: - Intensity tile

private struct MusicHapticsIntensityTile: View {
    let value: MusicHapticsStrength
    let isSelected: Bool
    let isEnabled: Bool
    let reduceMotion: Bool
    let pulse: Int
    let onTap: () -> Void

    @State private var rippleScale: CGFloat = 0.55
    @State private var rippleOpacity: Double = 0

    private let tileShape = RoundedRectangle(cornerRadius: 16, style: .continuous)

    private var ringDiameter: (Int) -> CGFloat {
        { index in 20 + CGFloat(index - 1) * 18 }
    }

    private var accentForeground: Color {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        guard UIColor(AppTheme.accent).getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return .white }
        let luminance = 0.2126 * red + 0.7152 * green + 0.0722 * blue
        return luminance > 0.62 ? .black : .white
    }

    var body: some View {
        Button(action: onTap) {
            VStack(spacing: 10) {
                ZStack {
                    if rippleOpacity > 0.001 {
                        Circle()
                            .strokeBorder(AppTheme.accent.opacity(0.55 * rippleOpacity), lineWidth: 2)
                            .frame(width: 88, height: 88)
                            .scaleEffect(rippleScale)
                    }
                    ForEach(1...value.ringCount, id: \.self) { index in
                        Circle()
                            .strokeBorder(
                                isSelected ? AppTheme.accent : AppTheme.subtle.opacity(0.45),
                                lineWidth: isSelected ? 2.5 : 1.5
                            )
                            .frame(width: ringDiameter(index), height: ringDiameter(index))
                    }
                }
                .frame(width: 92, height: 92)
                .frame(maxWidth: .infinity)
                .background(tileShape.fill(AppTheme.secondaryBackground))
                .overlay {
                    if isSelected {
                        tileShape.strokeBorder(AppTheme.accent.opacity(0.45), lineWidth: 1.5)
                    }
                }

                Text(value.title)
                    .font(.subheadline.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? accentForeground : AppTheme.subtle)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 5)
                    .background {
                        if isSelected {
                            Capsule(style: .continuous).fill(AppTheme.accent)
                        }
                    }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .onChange(of: pulse) { _, newValue in
            guard newValue > 0 else { return }
            playRipple()
        }
        .onChange(of: isSelected) { _, selected in
            if selected { playRipple() }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(value.title))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint(Text("Plays a short haptic preview at this intensity"))
        .accessibilityIdentifier("music-haptics-intensity-\(value.rawValue)")
    }

    private func playRipple() {
        if reduceMotion {
            rippleScale = 1
            rippleOpacity = 0.7
            withAnimation(.easeOut(duration: 0.3)) { rippleOpacity = 0 }
            return
        }
        rippleScale = 0.55
        rippleOpacity = 0.9
        withAnimation(.spring(response: 0.42, dampingFraction: 0.72)) {
            rippleScale = 1.12
        }
        withAnimation(.easeOut(duration: 0.55)) {
            rippleOpacity = 0
        }
    }
}

// MARK: - Learn more

struct MusicHapticsLearnMoreView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    learnMoreBlock(
                        title: "What Music Haptics does",
                        body: "When a supported song plays and Music Haptics is on, Listenify taps and pulses the iPhone's Taptic Engine in time with the music. It needs an iPhone with a Taptic Engine."
                    )
                    learnMoreBlock(
                        title: "Apple's haptic track",
                        body: "If Music Haptics is turned on in Settings → Accessibility → Music Haptics and Apple publishes a haptic track for the recording, Listenify plays that track. To find it, Listenify looks up the song's ISRC code in Deezer's public catalogue using only the title and artist. Apple's track is the same for every mode, so Full Mix and Vocals Only only change Listenify's own haptics."
                    )
                    learnMoreBlock(
                        title: "Listenify's on-device haptics",
                        body: "When Apple has no haptic track, Listenify finds beats in the song's audio on this device and taps along. Downloaded songs always work. Streamed songs are analysed once on Wi-Fi, which uses about as much data as playing the song."
                    )
                    learnMoreBlock(
                        title: "Full Mix and Vocals Only",
                        body: "Full Mix follows every beat Listenify finds: bass, drums and other rhythmic accents. Vocals Only keeps only the hits that come from the vocal range (about 150 Hz to 2 kHz) — voices and vocal-like melodies. Listenify estimates that range from the audio; it does not separate the vocal stem, so some songs may have few or no vocal hits."
                    )
                    learnMoreBlock(
                        title: "Intensity",
                        body: "Light, Medium and Strong scale how hard each tap plays. Tap a tile to choose a level and play a short test pattern. The values are starting points tuned for the Taptic Engine and can be adjusted after testing on a device."
                    )
                    learnMoreBlock(
                        title: "Play Sample",
                        body: "Play Sample plays up to 30 seconds of “\(MusicHapticsManager.sampleTitle)” by \(MusicHapticsManager.sampleArtist) from the music catalogue, with haptics in your selected mode and intensity. Your current song pauses while the sample plays and resumes where it was when the sample ends or you stop it. If the recording is not available, Listenify says so and plays nothing else."
                    )
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
            .background(AppTheme.background.ignoresSafeArea())
            .navigationTitle("Music Haptics")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func learnMoreBlock(title: LocalizedStringKey, body: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.headline)
                .foregroundStyle(AppTheme.primaryText)
            Text(body)
                .font(.subheadline)
                .foregroundStyle(AppTheme.subtle)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
