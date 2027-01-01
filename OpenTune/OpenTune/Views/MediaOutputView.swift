import AVFoundation
import AVKit
import Network
import OpenTuneCore
import SwiftUI
import UIKit

struct MediaOutputView: View {
    let song: Song?
    var onOpenAudioSettings: (() -> Void)?
    var onOpenAutoMix: (() -> Void)?

    @EnvironmentObject private var player: Player
    @EnvironmentObject private var localSync: LocalSyncManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var route = AudioRouteMonitor.shared
    @ObservedObject private var discovery = LocalAirPlayDiscovery.shared
    private let watchEngine = WSEEngineCoordinator.shared

    @State private var activeTransfer: PlaybackTransferCard?

    var body: some View {
        NavigationStack {
            List {
                if let song = player.current ?? song {
                    Section {
                        nowPlayingCard(song)
                            .listRowInsets(EdgeInsets(top: AppSpacing.xs, leading: AppSpacing.md, bottom: AppSpacing.xs, trailing: AppSpacing.md))
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                }

                if let card = visibleTransferCard {
                    Section {
                        transferGlassCard(card)
                            .listRowInsets(EdgeInsets(top: AppSpacing.xs, leading: AppSpacing.md, bottom: AppSpacing.xs, trailing: AppSpacing.md))
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                }

                if watchEngine.isPaired, let watch = watchEngine.pairedWatch {
                    watchTransferSection(watch)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }

                if !localSync.availableMacs.isEmpty, let song = player.current {
                    macTransferSection(song)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }

                Section {
                    if route.outputs.isEmpty {
                        Label("This iPhone", systemImage: "iphone")
                            .foregroundStyle(AppTheme.primaryText)
                            .padding(.horizontal, AppSpacing.md)
                            .padding(.vertical, 12)
                            .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous))
                            .listRowInsets(EdgeInsets(top: AppSpacing.xs, leading: AppSpacing.md, bottom: AppSpacing.xs, trailing: AppSpacing.md))
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                    } else {
                        ForEach(route.outputs) { output in
                            outputRow(output)
                                .listRowInsets(EdgeInsets(top: AppSpacing.xs, leading: AppSpacing.md, bottom: AppSpacing.xs, trailing: AppSpacing.md))
                                .listRowSeparator(.hidden)
                                .listRowBackground(Color.clear)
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
                        .listRowSeparator(.hidden)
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
                                .listRowInsets(EdgeInsets(top: AppSpacing.xs, leading: AppSpacing.md, bottom: AppSpacing.xs, trailing: AppSpacing.md))
                                .listRowBackground(Color.clear)
                        }
                    } header: {
                        Text("Nearby Devices (\(discovery.devices.count))")
                    } footer: {
                        Text("Speakers and TVs advertising on this Wi-Fi network. Tap one to choose it in AirPlay.")
                    }
                }

            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(
                LinearGradient(
                    colors: [AppTheme.accent.opacity(0.10), Color.clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
            )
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
        .presentationCornerRadius(34)
        .animation(transferAnimation, value: visibleTransferCard)
    }

    // MARK: - iPhone ↔ Apple Watch / Mac transfer

    private var watchPlayingTrack: LCWTrackSnapshot? {
        guard let snapshot = watchEngine.watchPlaybackSnapshot, snapshot.isPlaying else { return nil }
        return snapshot.track
    }

    private var visibleTransferCard: PlaybackTransferCard? {
        if let activeTransfer { return activeTransfer }
        if let track = watchPlayingTrack {
            return PlaybackTransferCard(destination: .watch, title: track.title)
        }
        return nil
    }

    private var transferAnimation: Animation {
        if reduceMotion { return .easeInOut(duration: 0.2) }
        switch visibleTransferCard?.destination {
        case .phone: return .easeInOut(duration: 0.35)
        default: return .spring(response: 0.45, dampingFraction: 0.82)
        }
    }

    @ViewBuilder
    private func watchTransferSection(_ watch: WSEDeviceIdentity) -> some View {
        Section {
            if let track = watchPlayingTrack {
                HStack(spacing: AppSpacing.sm) {
                    LCWWatchDeviceImageView(
                        modelIdentifier: watch.modelIdentifier,
                        deviceName: watch.deviceName,
                        height: 44
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Playing on Apple Watch")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(AppTheme.primaryText)
                        Text(track.title)
                            .font(.caption)
                            .foregroundStyle(AppTheme.subtle)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Button {
                        Haptics.selection()
                        transferFromWatch(track)
                    } label: {
                        Label("Transfer", systemImage: "iphone")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .accessibilityIdentifier("transfer-watch-to-iphone")
                }
            } else if let song = player.current {
                Button {
                    Haptics.selection()
                    transferToWatch(song)
                } label: {
                    HStack(spacing: AppSpacing.sm) {
                        LCWWatchDeviceImageView(
                            modelIdentifier: watch.modelIdentifier,
                            deviceName: watch.deviceName,
                            height: 48
                        )
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Play on Apple Watch")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(AppTheme.primaryText)
                            Text(watch.deviceName)
                                .font(.caption)
                                .foregroundStyle(AppTheme.subtle)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "applewatch.and.arrow.forward")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(AppTheme.textAccent)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("play-on-apple-watch")
            }
        } header: {
            Text("Apple Watch")
        } footer: {
            if watchPlayingTrack == nil, player.current != nil {
                Text("Transfers the song playing on this iPhone to your paired Apple Watch.")
            }
        }
    }

    @ViewBuilder
    private func macTransferSection(_ song: Song) -> some View {
        Section("Mac") {
            ForEach(localSync.availableMacs) { mac in
                Button {
                    Haptics.selection()
                    transferToMac(song, device: mac)
                } label: {
                    HStack(spacing: AppSpacing.sm) {
                        Image(systemName: "macbook")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(AppTheme.textAccent)
                            .frame(width: 32)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Play on Mac")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(AppTheme.primaryText)
                            Text(mac.name)
                                .font(.caption)
                                .foregroundStyle(AppTheme.subtle)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "macbook.badge.checkmark")
                            .font(.title3)
                            .foregroundStyle(AppTheme.textAccent)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("play-on-mac")
            }
        }
    }

    private func transferGlassCard(_ card: PlaybackTransferCard) -> some View {
        HStack(spacing: AppSpacing.sm) {
            Image(systemName: card.symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(AppTheme.textAccent)
            Text(card.text)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppTheme.primaryText)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, AppSpacing.md)
        .padding(.vertical, 14)
        .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.md, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("playback-transfer-card")
        .transition(card.transition)
    }

    private func transferToWatch(_ song: Song) {
        let position = player.position
        player.pause()
        watchEngine.transferPlaybackToWatch(song: song, position: position)
        withAnimation(transferAnimation) {
            activeTransfer = PlaybackTransferCard(destination: .watch, title: song.title)
        }
    }

    private func transferFromWatch(_ track: LCWTrackSnapshot) {
        let position = watchEngine.watchPlaybackSnapshot?.interpolatedPosition() ?? 0
        watchEngine.transferPlaybackToPhone()
        let song: Song
        if let current = player.current, current.videoId == track.id {
            song = current
        } else {
            song = Song(
                videoId: track.id,
                title: track.title,
                artist: track.artist,
                thumbnailUrl: track.artworkID,
                durationText: Self.clock(track.duration)
            )
        }
        player.play([song], source: .named(String(localized: "Apple Watch"), icon: "applewatch"))
        if position > 1 {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(450))
                if player.current?.videoId == song.videoId { player.seek(to: position) }
            }
        }
        withAnimation(transferAnimation) {
            activeTransfer = PlaybackTransferCard(destination: .phone, title: track.title)
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            if activeTransfer?.destination == .phone {
                withAnimation(transferAnimation) { activeTransfer = nil }
            }
        }
    }

    private func transferToMac(_ song: Song, device: PairedDevice) {
        localSync.playOnMac(song: song, position: player.position)
        withAnimation(transferAnimation) {
            activeTransfer = PlaybackTransferCard(destination: .mac, title: song.title)
        }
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

    private func outputRow(_ output: MediaOutputRoute) -> some View {
        ZStack {
            HStack(spacing: AppSpacing.sm) {
                Image.symbol(output.icon)
                    .symbolRenderingMode(InternalSymbols.symbol(named: output.icon) == nil ? nil : .multicolor)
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
        .padding(.horizontal, AppSpacing.md)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .liquidGlass(
            in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous),
            tint: AppTheme.accent.opacity(0.10)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(output.name), \(output.detail)")
        .accessibilityValue(Text("Playing here"))
        .accessibilityHint("Opens the system picker to choose another device")
        .accessibilityAddTraits(.isButton)
    }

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
        .padding(.horizontal, AppSpacing.md)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .liquidGlass(
            in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous),
            tint: playingHere ? AppTheme.accent.opacity(0.10) : nil
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(device)
        .accessibilityValue(playingHere ? Text("Playing here") : Text("AirPlay device"))
        .accessibilityHint("Opens the system picker to play on this device")
        .accessibilityAddTraits(.isButton)
    }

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
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .liquidGlass(
            in: RoundedRectangle(cornerRadius: AppRadius.xl, style: .continuous),
            tint: AppTheme.accent.opacity(0.08)
        )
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

private struct PlaybackTransferCard: Equatable {
    enum Destination: Equatable {
        case watch
        case phone
        case mac
    }

    let destination: Destination
    let title: String

    var symbol: String {
        switch destination {
        case .watch: return "applewatch.and.arrow.forward"
        case .phone: return "iphone"
        case .mac: return "macbook.badge.checkmark"
        }
    }

    var text: String {
        switch destination {
        case .watch: return "Playing \(title) on Apple Watch"
        case .phone: return "Playing \(title) on iPhone"
        case .mac: return "Playing \(title) Mac"
        }
    }

    var transition: AnyTransition {
        switch destination {
        case .watch:
            return .asymmetric(
                insertion: .move(edge: .bottom).combined(with: .scale(scale: 0.9)).combined(with: .opacity),
                removal: .opacity
            )
        case .phone:
            return .asymmetric(
                insertion: .move(edge: .top).combined(with: .opacity),
                removal: .move(edge: .bottom).combined(with: .opacity)
            )
        case .mac:
            return .asymmetric(
                insertion: .scale(scale: 0.94, anchor: .topTrailing).combined(with: .opacity),
                removal: .opacity
            )
        }
    }
}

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
            .liquidGlass(
                in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous),
                tint: AppTheme.accent.opacity(0.08),
                interactive: true
            )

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

struct MediaOutputRoute: Identifiable, Equatable {
    let id: String
    let name: String
    let detail: String
    let icon: String
    let port: String
    var channels = 0
    var spatialAudio = false
}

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

    private nonisolated static func deviceName(for result: NWBrowser.Result) -> String? {
        guard case let .service(name: name, type: _, domain: _, interface: _) = result.endpoint else {
            return nil
        }
        let human = name.split(separator: "@").last.map(String.init) ?? name
        let trimmed = human.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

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
        polling = Task { [weak self] in
            while !Task.isCancelled {
                self?.readDetection()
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
        case .bluetoothA2DP, .bluetoothLE, .bluetoothHFP: return InternalSymbol.bluetooth.name
        case .headphones: return "headphones"
        case .builtInSpeaker, .builtInReceiver: return "iphone"
        case .carAudio: return InternalSymbol.carPlay.name
        case .HDMI, .displayPort: return "tv"
        case .usbAudio: return "cable.connector"
        default: return "hifispeaker"
        }
    }
}
