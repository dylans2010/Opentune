import AVFoundation
import AVKit
import Network
import OpenTuneCore
import SwiftUI
import UIKit

/// Where the song is playing: the outputs the session reports, the device
/// volume, the real format, and every receiver the app can hear.
///
/// iOS owns the AirPlay list, so this sheet never invents one — it lists what
/// the session is on, what Bonjour can hear, and hands switching to the system
/// picker. It carries no song actions; those stay on the player's like check.
struct MediaOutputView: View {
    let song: Song?
    /// Open the player's own sound screens from here; the sheet is replaced.
    var onOpenAudioSettings: (() -> Void)?
    var onOpenAutoMix: (() -> Void)?

    @EnvironmentObject private var player: Player
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var route = AudioRouteMonitor.shared
    @ObservedObject private var discovery = LocalAirPlayDiscovery.shared

    var body: some View {
        NavigationStack {
            List {
                if let song = player.current ?? song {
                    Section {
                        nowPlayingCard(song)
                            .listRowInsets(EdgeInsets(top: AppSpacing.xs, leading: AppSpacing.md, bottom: AppSpacing.xs, trailing: AppSpacing.md))
                            .listRowBackground(Color.clear)
                    }
                }

                Section {
                    if route.outputs.isEmpty {
                        Label("This iPhone", systemImage: "iphone")
                            .foregroundStyle(AppTheme.primaryText)
                    } else {
                        ForEach(route.outputs) { output in
                            outputRow(output)
                        }
                    }
                } header: {
                    Text("Playing On")
                }

                Section {
                    HStack(spacing: AppSpacing.sm) {
                        Image(systemName: volumeSymbol)
                            .foregroundStyle(AppTheme.subtle)
                            .frame(width: 24)
                            .accessibilityHidden(true)
                        SystemVolumeSlider(tint: UIColor(AppTheme.accent))
                            .frame(height: 30)
                            .accessibilityLabel("Volume")
                        Text("\(Int((route.volume * 100).rounded()))%")
                            .font(.footnote.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(AppTheme.subtle)
                            .frame(width: 44, alignment: .trailing)
                    }
                } header: {
                    Text("Volume")
                } footer: {
                    Text(route.volume <= 0.001
                         ? "The device volume is all the way down, so nothing will be heard."
                         : "This is the device output volume; the player's own fades are separate.")
                }

                Section {
                    LabeledContent("Sample Rate", value: route.sampleRate > 0
                                   ? String(format: "%.1f kHz", route.sampleRate / 1000)
                                   : String(localized: "Not reported"))
                    LabeledContent("Channels", value: channelText)
                    LabeledContent("Most Channels Supported", value: route.maximumChannelCount > 0
                                   ? "\(route.maximumChannelCount)"
                                   : String(localized: "Not reported"))
                    LabeledContent("Output Latency", value: milliseconds(route.outputLatency))
                    LabeledContent("Buffer", value: milliseconds(route.bufferDuration))
                    LabeledContent("AirPlay", value: route.isOnAirPlay ? String(localized: "Active") : String(localized: "Not in use"))
                    if route.spatialAudioEnabled {
                        LabeledContent("Spatial Audio", value: String(localized: "On for this output"))
                    }
                } header: {
                    Text("Output")
                } footer: {
                    Text("Reported by the audio session for what is playing right now.")
                }

                if player.current != nil {
                    streamSection
                    soundSection
                }

                Section {
                    AirPlayRouteButton()
                        .listRowInsets(EdgeInsets(top: AppSpacing.xs, leading: AppSpacing.md, bottom: AppSpacing.xs, trailing: AppSpacing.md))
                        .listRowBackground(Color.clear)
                } header: {
                    Text("Other Devices")
                } footer: {
                    Text(route.multipleRoutesDetected
                         ? "Nearby devices are available. Tap AirPlay to choose one; the one playing is checked here."
                         : "Looking for nearby devices… iOS lists AirPlay devices when the picker opens, and marks the one playing with a check.")
                }

                if !discovery.devices.isEmpty {
                    Section {
                        ForEach(discovery.devices, id: \.self) { device in
                            nearbyRow(device)
                        }
                    } header: {
                        Text("Nearby Devices (\(discovery.devices.count))")
                    } footer: {
                        Text("Speakers and TVs advertising on this Wi-Fi network. Tap one to choose it in AirPlay.")
                    }
                }

            }
            .navigationTitle("Speakers & AirPlay")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                AudioRouteMonitor.shared.start()
                LocalAirPlayDiscovery.shared.start()
            }
            .onDisappear {
                AudioRouteMonitor.shared.stop()
                LocalAirPlayDiscovery.shared.stop()
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func outputDetail(_ output: MediaOutputRoute) -> String {
        var parts = [output.detail]
        if output.channels > 0 {
            parts.append(output.channels == 1
                         ? String(localized: "1 channel")
                         : String(format: String(localized: "%d channels"), output.channels))
        }
        if output.spatialAudio { parts.append(String(localized: "Spatial Audio")) }
        return parts.joined(separator: " · ")
    }

    private var volumeSymbol: String {
        switch route.volume {
        case ...0.001: return "speaker.slash.fill"
        case ..<0.34: return "speaker.wave.1.fill"
        case ..<0.67: return "speaker.wave.2.fill"
        default: return "speaker.wave.3.fill"
        }
    }

    private var channelText: String {
        switch route.channelCount {
        case ...0: return String(localized: "Not reported")
        case 1: return String(localized: "1 (Mono)")
        case 2: return String(localized: "2 (Stereo)")
        default: return "\(route.channelCount)"
        }
    }

    private func milliseconds(_ seconds: Double) -> String {
        seconds > 0 ? String(format: "%.0f ms", seconds * 1000) : String(localized: "Not reported")
    }

    /// What is being decoded for the song that is playing, straight from the
    /// player's own diagnostics.
    private var streamSection: some View {
        let diagnostics = player.diagnostics
        return Section {
            LabeledContent("Source", value: diagnostics.isOffline
                           ? String(localized: "Downloaded file")
                           : (diagnostics.isHLS ? String(localized: "HLS stream") : String(localized: "Stream")))
            LabeledContent("Codec", value: diagnostics.codec ?? String(localized: "Not reported"))
            LabeledContent("Bitrate", value: diagnostics.bitrateKbps.map { "\($0) kbps" } ?? String(localized: "Not reported"))
            if let loudness = diagnostics.loudnessDb {
                LabeledContent("Loudness", value: String(format: "%+.1f dB", loudness))
            }
            if let gain = diagnostics.normalizationGainDb {
                LabeledContent("Volume Leveling", value: String(format: "%+.1f dB", gain))
            }
            if let gain = diagnostics.replayGainDb {
                LabeledContent("ReplayGain", value: String(format: "%+.1f dB", gain))
            }
            if player.speed != 1 {
                LabeledContent("Speed", value: String(format: "%.2g×", player.speed))
            }
        } header: {
            Text("This Song")
        } footer: {
            Text("What the player is decoding right now. Values the stream does not report are left out.")
        }
    }

    /// Whether the player's own processing is really running on this song,
    /// with the way in to change it.
    private var soundSection: some View {
        let diagnostics = player.diagnostics
        return Section {
            LabeledContent("Equalizer & Effects", value: diagnostics.isEqualizerActive
                           ? String(localized: "Processing")
                           : String(localized: "Not processing"))
            LabeledContent("AutoMix", value: autoMixText)
            LabeledContent("Gapless", value: diagnostics.isGaplessQueued
                           ? String(localized: "Next song queued")
                           : String(localized: "Not queued"))
            if let onOpenAudioSettings {
                Button {
                    Haptics.selection()
                    onOpenAudioSettings()
                } label: {
                    Label("Audio Settings", systemImage: "slider.horizontal.3")
                }
            }
            if let onOpenAutoMix {
                Button {
                    Haptics.selection()
                    onOpenAutoMix()
                } label: {
                    Label("AutoMix", systemImage: "arrow.triangle.merge")
                }
            }
        } header: {
            Text("Sound")
        } footer: {
            Text(diagnostics.effectsPipeline.summary)
        }
    }

    private var autoMixText: String {
        if player.activeTransitionPlan != nil { return String(localized: "Blending now") }
        let duration = player.crossfadeDuration
        return duration > 0
            ? String(format: String(localized: "%.0f s crossfade"), duration)
            : String(localized: "Off")
    }

    /// Every row here is an output the song is really on, so each carries its
    /// check; tapping one opens the system picker to move the song elsewhere.
    private func outputRow(_ output: MediaOutputRoute) -> some View {
        ZStack {
            HStack(spacing: AppSpacing.sm) {
                Image(systemName: output.icon)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(AppTheme.textAccent)
                    .frame(width: 28)

                VStack(alignment: .leading, spacing: 2) {
                    Text(output.name)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(AppTheme.primaryText)
                    Text(outputDetail(output))
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                }

                Spacer(minLength: 0)

                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(AppTheme.textAccent)
                    .accessibilityHidden(true)
            }

            AirPlayRoutePicker()
                .opacity(0.02)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(output.name), \(output.detail)")
        .accessibilityValue(Text("Playing here"))
        .accessibilityHint("Opens the system picker to choose another device")
        .accessibilityAddTraits(.isButton)
    }

    /// A receiver discovered over Bonjour, checked when the song is already on
    /// it; tapping hands the choice to the system picker, which owns switching.
    private func nearbyRow(_ device: String) -> some View {
        let playingHere = route.outputs.contains {
            $0.name.localizedCaseInsensitiveContains(device) || device.localizedCaseInsensitiveContains($0.name)
        }

        return ZStack {
            HStack(spacing: AppSpacing.sm) {
                Image(systemName: "hifispeaker.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(playingHere ? AppTheme.textAccent : AppTheme.subtle)
                    .frame(width: 28)

                VStack(alignment: .leading, spacing: 2) {
                    Text(device)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(AppTheme.primaryText)
                    Text(playingHere ? String(localized: "Playing here") : String(localized: "AirPlay device"))
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                }

                Spacer(minLength: 0)

                if playingHere {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(AppTheme.textAccent)
                        .accessibilityHidden(true)
                }
            }

            AirPlayRoutePicker()
                .opacity(0.02)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(device)
        .accessibilityValue(playingHere ? Text("Playing here") : Text("AirPlay device"))
        .accessibilityHint("Opens the system picker to play on this device")
        .accessibilityAddTraits(.isButton)
    }

    /// What is being sent where, without the player's own actions: those stay
    /// on the player's like check.
    private func nowPlayingCard(_ song: Song) -> some View {
        VStack(spacing: AppSpacing.sm) {
            HStack(spacing: AppSpacing.sm) {
                Artwork(url: song.thumbnailUrl, size: Art.card, corner: AppRadius.md)
                    .frame(width: 52, height: 52)

                VStack(alignment: .leading, spacing: 2) {
                    Text(song.title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(AppTheme.primaryText)
                        .lineLimit(1)
                    Text(song.artist)
                        .font(.caption)
                        .foregroundStyle(AppTheme.subtle)
                        .lineLimit(1)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text("\(song.title) by \(song.artist)"))

                Spacer(minLength: 0)

                HStack(spacing: 2) {
                    transportButton("backward.fill", label: "Previous") { player.previous() }
                    transportButton(player.isPlaying ? "pause.fill" : "play.fill", label: player.isPlaying ? "Pause" : "Play", size: 22) {
                        player.toggle()
                    }
                    transportButton("forward.fill", label: "Next") { player.next() }
                }
            }

            ProgressReader { progress in
                VStack(spacing: 4) {
                    ProgressView(value: min(max(progress.fraction, 0), 1))
                        .tint(AppTheme.accent)
                    HStack {
                        Text(Self.clock(progress.position))
                        Spacer()
                        Text(Self.clock(progress.duration))
                    }
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(AppTheme.subtle)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Playback position")
                .accessibilityValue("\(Self.clock(progress.position)) of \(Self.clock(progress.duration))")
            }
        }
    }

    private func transportButton(
        _ symbol: String,
        label: LocalizedStringKey,
        size: CGFloat = 16,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(AppTheme.primaryText)
                .frame(width: 40, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// A row that looks like a button and is one: the system route picker sits over
/// it with almost no opacity, so a tap opens AirPlay exactly as the system does.
struct AirPlayRouteButton: View {
    var body: some View {
        ZStack {
            HStack(spacing: AppSpacing.sm) {
                Image(systemName: "airplayaudio")
                    .font(.system(size: 20, weight: .semibold))
                Text("AirPlay")
                    .font(.body.weight(.semibold))
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(AppTheme.subtle)
            }
            .foregroundStyle(AppTheme.primaryText)
            .padding(.horizontal, AppSpacing.md)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            .background(AppTheme.card, in: RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous))

            AirPlayRoutePicker()
                .opacity(0.02)
                .accessibilityHidden(true)
        }
        .accessibilityElement()
        .accessibilityLabel("AirPlay")
        .accessibilityHint("Opens the system picker to choose a speaker or device")
        .accessibilityAddTraits(.isButton)
    }
}

struct AirPlayRoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = false
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

/// One output the audio session reports, and whether the song is on it.
struct MediaOutputRoute: Identifiable, Equatable {
    let id: String
    let name: String
    let detail: String
    let icon: String
    let port: String
    var channels = 0
    var spatialAudio = false
}

/// AirPlay receivers advertised on the local network, found with Bonjour.
///
/// iOS has no public route enumeration, but receivers do publish `_airplay`
/// services, so their names are real and can be listed here; actually switching
/// output still belongs to the system picker. Browsing needs the local network
/// permission declared in Info.plist (`NSLocalNetworkUsageDescription` and the
/// `_airplay._tcp` entry in `NSBonjourServices`).
@MainActor
final class LocalAirPlayDiscovery: ObservableObject {
    static let shared = LocalAirPlayDiscovery()

    @Published private(set) var devices: [String] = []

    private var browser: NWBrowser?

    func start() {
        guard browser == nil else { return }
        let parameters = NWParameters.tcp
        parameters.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjour(type: "_airplay._tcp", domain: nil), using: parameters)
        browser.browseResultsChangedHandler = { results, _ in
            let names = Set(results.compactMap(Self.deviceName(for:))).sorted()
            Task { @MainActor in LocalAirPlayDiscovery.shared.apply(names) }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    func stop() {
        browser?.cancel()
        browser = nil
        if !devices.isEmpty { devices = [] }
    }

    private func apply(_ names: [String]) {
        guard devices != names else { return }
        devices = names
    }

    /// Receivers advertise "DeviceID@Living Room"; the listener only needs the
    /// human half.
    private nonisolated static func deviceName(for result: NWBrowser.Result) -> String? {
        guard case let .service(name: name, type: _, domain: _, interface: _) = result.endpoint else {
            return nil
        }
        let human = name.split(separator: "@").last.map(String.init) ?? name
        let trimmed = human.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// The audio route the song is on, kept current from the system notifications.
@MainActor
final class AudioRouteMonitor: ObservableObject {
    static let shared = AudioRouteMonitor()

    @Published private(set) var outputs: [MediaOutputRoute] = []
    @Published private(set) var multipleRoutesDetected = false
    @Published private(set) var sampleRate: Double = 0
    @Published private(set) var channelCount: Int = 0
    @Published private(set) var maximumChannelCount: Int = 0
    @Published private(set) var outputLatency: Double = 0
    @Published private(set) var bufferDuration: Double = 0
    @Published private(set) var volume: Float = AVAudioSession.sharedInstance().outputVolume

    var spatialAudioEnabled: Bool {
        outputs.contains(where: \.spatialAudio)
    }

    var isOnAirPlay: Bool {
        outputs.contains { $0.port == AVAudioSession.Port.airPlay.rawValue }
    }

    private let detector = AVRouteDetector()
    private var routeObserver: NSObjectProtocol?
    private var polling: Task<Void, Never>?
    private var volumeObservation: NSKeyValueObservation?

    private init() {}

    func start() {
        refresh()
        detector.isRouteDetectionEnabled = true
        guard routeObserver == nil else { return }
        // KVO reports off the main thread.
        volumeObservation = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.initial, .new]) { @Sendable session, _ in
            let value = session.outputVolume
            Task { @MainActor in
                if AudioRouteMonitor.shared.volume != value { AudioRouteMonitor.shared.volume = value }
            }
        }
        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        // The detector updates asynchronously and without a callback of its
        // own that is safe to rely on here, so it is read while the sheet is up.
        polling = Task { [weak self] in
            while !Task.isCancelled {
                self?.readDetection()
                // Latency and buffer size move without a route change.
                self?.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    func stop() {
        detector.isRouteDetectionEnabled = false
        polling?.cancel()
        polling = nil
        volumeObservation?.invalidate()
        volumeObservation = nil
        if let routeObserver {
            NotificationCenter.default.removeObserver(routeObserver)
            self.routeObserver = nil
        }
    }

    private func readDetection() {
        let detected = detector.multipleRoutesDetected
        guard multipleRoutesDetected != detected else { return }
        multipleRoutesDetected = detected
    }

    private func refresh() {
        let session = AVAudioSession.sharedInstance()
        let next = session.currentRoute.outputs.map { output in
            MediaOutputRoute(
                id: output.uid.isEmpty ? output.portName : output.uid,
                name: output.portName,
                detail: Self.describe(output.portType),
                icon: Self.symbol(for: output.portType),
                port: output.portType.rawValue,
                channels: output.channels?.count ?? 0,
                spatialAudio: output.isSpatialAudioEnabled
            )
        }
        if maximumChannelCount != session.maximumOutputNumberOfChannels { maximumChannelCount = session.maximumOutputNumberOfChannels }
        if outputLatency != session.outputLatency { outputLatency = session.outputLatency }
        if bufferDuration != session.ioBufferDuration { bufferDuration = session.ioBufferDuration }
        if sampleRate != session.sampleRate { sampleRate = session.sampleRate }
        if channelCount != session.outputNumberOfChannels { channelCount = session.outputNumberOfChannels }
        guard outputs != next else { return }
        outputs = next
    }

    private static func describe(_ port: AVAudioSession.Port) -> String {
        switch port {
        case .airPlay: return String(localized: "AirPlay")
        case .bluetoothA2DP, .bluetoothLE, .bluetoothHFP: return String(localized: "Bluetooth")
        case .headphones: return String(localized: "Headphones")
        case .builtInSpeaker: return String(localized: "Built-in Speaker")
        case .builtInReceiver: return String(localized: "Receiver")
        case .carAudio: return String(localized: "Car Audio")
        case .HDMI: return String(localized: "HDMI")
        case .displayPort: return String(localized: "DisplayPort")
        case .usbAudio: return String(localized: "USB Audio")
        case .lineOut: return String(localized: "Line Out")
        default: return String(localized: "Audio Device")
        }
    }

    private static func symbol(for port: AVAudioSession.Port) -> String {
        switch port {
        case .airPlay: return "airplayaudio"
        case .bluetoothA2DP, .bluetoothLE, .bluetoothHFP: return "dot.radiowaves.left.and.right"
        case .headphones: return "headphones"
        case .builtInSpeaker, .builtInReceiver: return "iphone"
        case .carAudio: return "car.fill"
        case .HDMI, .displayPort: return "tv"
        case .usbAudio: return "cable.connector"
        default: return "hifispeaker"
        }
    }
}
