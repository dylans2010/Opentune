import AVFoundation
import AVKit
import OpenTuneCore
import SwiftUI
import UIKit

struct VideoPlayerView: View {
    @EnvironmentObject private var player: Player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    @State private var controlsVisible = true
    @State private var hideTask: Task<Void, Never>?
    @State private var fills = false
    @State private var locked = false
    @State private var scrub: Double?
    @State private var skipFlash: SkipFlash?
    @State private var dragOffset: CGFloat = 0
    @State private var pipRequest = 0
    @State private var pipPossible = false
    @State private var capturedFrame: CapturedFrame?
    @State private var brightnessStart: CGFloat?
    @State private var brightness: CGFloat = 0.5
    @State private var showsBrightness = false
    @State private var subtitleOptions: [AVMediaSelectionOption] = []
    @State private var audioOptions: [AVMediaSelectionOption] = []
    @State private var selectedSubtitle: String?
    @State private var selectedAudio: String?
    @State private var muted = false
    @State private var sleepTask: Task<Void, Never>?
    @State private var sleepMinutes: Int?

    private struct SkipFlash: Equatable {
        let id = UUID()
        let forward: Bool
    }

    struct CapturedFrame: Identifiable {
        let id = UUID()
        let image: UIImage
    }

    private var isLandscape: Bool { verticalSizeClass == .compact }

    private static var activeScreen: UIScreen? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }?.screen
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if isLandscape {
                if let surface = player.videoSurface {
                    VideoSurface(player: surface, fills: fills, pipRequest: pipRequest, pipPossible: $pipPossible)
                        .ignoresSafeArea()
                        .scaleEffect(1 - min(0.12, dragOffset / 1800))
                        .offset(y: dragOffset)
                        .gesture(pinchToFill)
                }
                gestureLayer
            } else {
                portraitLayout
            }

            if let skipFlash {
                skipIndicator(skipFlash)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                    .id(skipFlash.id)
            }

            if showsBrightness {
                brightnessIndicator
                    .transition(.opacity)
            }

            if locked {
                lockedOverlay
            } else if controlsVisible && isLandscape {
                controls
                    .transition(.opacity)
            }
        }
        .statusBarHidden(!controlsVisible || isLandscape)
        .persistentSystemOverlays(controlsVisible ? .automatic : .hidden)
        .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: controlsVisible)
        .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: locked)
        .animation(.easeOut(duration: 0.2), value: skipFlash)
        .preferredColorScheme(.dark)
        .screenshotShareContext(player.current.map { .song($0) })
        .onAppear {
            brightness = Self.activeScreen?.brightness ?? 0.5
            OrientationController.setAllowsLandscape(true)
            scheduleHide()
            loadMediaOptions()
        }
        .onDisappear {
            hideTask?.cancel()
            sleepTask?.cancel()
            OrientationController.setAllowsLandscape(false)
        }
        .onChange(of: player.current?.videoId) { _, _ in loadMediaOptions() }
        .sheet(item: $capturedFrame) { frame in
            CapturedFrameSheet(frame: frame, title: player.current?.title ?? "Frame")
        }
    }

    // MARK: Portrait

    private var portraitLayout: some View {
        VStack(spacing: 0) {
            topBar
                .padding(.horizontal, 18)
                .padding(.top, 6)
            Spacer(minLength: 12)
            ZStack {
                if let surface = player.videoSurface {
                    VideoSurface(player: surface, fills: fills, pipRequest: pipRequest, pipPossible: $pipPossible)
                        .gesture(pinchToFill)
                }
                gestureLayer
            }
            .aspectRatio(fills ? 1 : 16 / 9, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: fills ? 0 : 18, style: .continuous))
            .padding(.horizontal, fills ? 0 : 12)
            .scaleEffect(1 - min(0.12, dragOffset / 1800))
            .offset(y: dragOffset)
            .animation(.smooth(duration: 0.3), value: fills)
            Spacer(minLength: 16)
            VStack(spacing: 22) {
                ProgressReader { progress in
                    VideoScrubber(position: scrub ?? progress.position, duration: progress.duration, scrub: $scrub) { target in
                        player.seek(to: target)
                    } onChanging: {}
                }
                transport
                portraitToolGrid
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 18)
            .foregroundStyle(.white)
        }
        .gesture(dismissDrag)
    }

    private var portraitToolGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 12) {
            toolTile(PlaybackSpeed.label(player.speed), symbol: "gauge.with.dots.needle.67percent") {
                let options = PlaybackSpeed.options
                let index = options.firstIndex(of: player.speed) ?? 3
                player.speed = options[(index + 1) % options.count]
            }
            toolTile(player.repeatMode == .one ? "Looping" : "Loop", symbol: "repeat.1", active: player.repeatMode == .one) {
                player.repeatMode = player.repeatMode == .one ? .off : .one
            }
            toolTile(muted ? "Muted" : "Sound", symbol: muted ? "speaker.slash.fill" : "speaker.wave.2.fill", active: muted) {
                muted.toggle()
                player.videoSurface?.isMuted = muted
            }
            toolTile(fills ? "Fit" : "Fill", symbol: fills ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") {
                fills.toggle()
            }
            toolTile("Restart", symbol: "backward.end.alt.fill") {
                player.seek(to: 0)
            }
            toolTile("Frame", symbol: "camera.viewfinder") {
                captureFrame()
            }
            toolTile(sleepMinutes.map { "\($0) min" } ?? "Sleep", symbol: "moon.zzz.fill", active: sleepMinutes != nil) {
                cycleSleepTimer()
            }
            toolTile("Rotate", symbol: "rectangle.landscape.rotate") {
                OrientationController.rotate(to: .landscapeRight)
            }
        }
    }

    private func toolTile(_ title: String, symbol: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 48, height: 48)
                    .foregroundStyle(active ? Color.black : Color.white)
                    .background(active ? AnyShapeStyle(AppTheme.accent) : AnyShapeStyle(.clear), in: Circle())
                    .liquidGlass(in: Circle(), interactive: true)
                    .contentTransition(.symbolEffect(.replace))
                Text(title)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.white.opacity(0.8))
                    .lineLimit(1)
                    .contentTransition(.numericText())
            }
        }
        .buttonStyle(PlayerPressButtonStyle())
        .accessibilityLabel(title)
    }

    private func stepFrame(_ count: Int) {
        guard let item = player.videoSurface?.currentItem else { return }
        if player.isPlaying { player.toggle() }
        item.step(byCount: count)
        poke()
    }

    private func cycleSleepTimer() {
        let steps: [Int?] = [nil, 15, 30, 60]
        let index = steps.firstIndex(where: { $0 == sleepMinutes }) ?? 0
        sleepMinutes = steps[(index + 1) % steps.count]
        sleepTask?.cancel()
        guard let minutes = sleepMinutes else { return }
        sleepTask = Task {
            try? await Task.sleep(for: .seconds(Double(minutes) * 60))
            guard !Task.isCancelled else { return }
            if player.isPlaying { player.toggle() }
            sleepMinutes = nil
        }
    }

    // MARK: Gestures

    private var gestureLayer: some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                tapZone(forward: false)
                    .gesture(brightnessDrag(height: geometry.size.height))
                tapZone(forward: true)
                    .gesture(dismissDrag)
            }
        }
        .ignoresSafeArea()
    }

    private func tapZone(forward: Bool) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                guard !locked else { return }
                skip(forward ? 10 : -10)
            }
            .onTapGesture {
                guard !locked else {
                    flashUnlock()
                    return
                }
                toggleControls()
            }
    }

    private var pinchToFill: some Gesture {
        MagnifyGesture()
            .onEnded { value in
                guard !locked else { return }
                let wantsFill = value.magnification > 1
                if wantsFill != fills {
                    fills = wantsFill
                    Haptics.selection()
                }
            }
    }

    private var dismissDrag: some Gesture {
        DragGesture(minimumDistance: 24)
            .onChanged { value in
                guard !locked, value.translation.height > 0, abs(value.translation.height) > abs(value.translation.width) else { return }
                dragOffset = value.translation.height
            }
            .onEnded { value in
                guard !locked else { return }
                if value.translation.height > 140 || value.predictedEndTranslation.height > 360 {
                    close()
                } else {
                    withAnimation(.snappy(duration: 0.25)) { dragOffset = 0 }
                }
            }
    }

    private func brightnessDrag(height: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 16)
            .onChanged { value in
                guard !locked, abs(value.translation.height) > abs(value.translation.width) else { return }
                if brightnessStart == nil { brightnessStart = Self.activeScreen?.brightness ?? brightness }
                let next = min(1, max(0, (brightnessStart ?? 0.5) - value.translation.height / max(height, 1)))
                Self.activeScreen?.brightness = next
                brightness = next
                showsBrightness = true
            }
            .onEnded { _ in
                brightnessStart = nil
                Task {
                    try? await Task.sleep(for: .seconds(0.8))
                    withAnimation { showsBrightness = false }
                }
            }
    }

    // MARK: Controls

    private var controls: some View {
        ZStack {
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.65), location: 0),
                    .init(color: .clear, location: 0.28),
                    .init(color: .clear, location: 0.6),
                    .init(color: .black.opacity(0.75), location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                topBar
                Spacer()
                transport
                Spacer()
                bottomBar
            }
            .padding(.horizontal, isLandscape ? 28 : 18)
            .padding(.vertical, isLandscape ? 10 : 12)
        }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            circleButton("chevron.down", label: "Close video") { close() }

            VStack(alignment: .leading, spacing: 2) {
                Text(player.current?.title ?? "")
                    .font(.headline)
                    .lineLimit(1)
                Text(player.current?.artist ?? "")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if pipPossible {
                circleButton("pip.enter", label: "Picture in Picture") {
                    pipRequest += 1
                }
            }

            AirPlayButton(activeTint: UIColor(AppTheme.accent), glyphTint: .white)
                .frame(width: 30, height: 30)
                .frame(width: 42, height: 42)
                .liquidGlass(in: Circle(), interactive: true)
                .accessibilityLabel("AirPlay")

            optionsMenu
        }
        .foregroundStyle(.white)
    }

    private var transport: some View {
        HStack(spacing: isLandscape ? 54 : 30) {
            transportButton("backward.frame.fill", size: 22, label: "Previous frame") { stepFrame(-1) }
            transportButton("gobackward.10", size: 28, label: "Back 10 seconds") { skip(-10) }
            Button {
                Haptics.impact(.light)
                player.toggle()
                poke()
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 34, weight: .bold))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 76, height: 76)
                    .liquidGlass(in: Circle(), interactive: true)
            }
            .buttonStyle(PlayerPressButtonStyle())
            .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            transportButton("goforward.10", size: 28, label: "Forward 10 seconds") { skip(10) }
            transportButton("forward.frame.fill", size: 22, label: "Next frame") { stepFrame(1) }
        }
        .foregroundStyle(.white)
    }

    private var bottomBar: some View {
        VStack(spacing: 10) {
            ProgressReader { progress in
                VideoScrubber(position: scrub ?? progress.position, duration: progress.duration, scrub: $scrub) { target in
                    player.seek(to: target)
                    poke()
                } onChanging: {
                    poke()
                }
            }
            HStack(spacing: 18) {
                chip(PlaybackSpeed.label(player.speed), symbol: "gauge.with.dots.needle.67percent") {
                    let options = PlaybackSpeed.options
                    let index = options.firstIndex(of: player.speed) ?? 3
                    player.speed = options[(index + 1) % options.count]
                }
                chip(player.repeatMode == .one ? "Looping" : "Loop", symbol: "repeat.1", active: player.repeatMode == .one) {
                    player.repeatMode = player.repeatMode == .one ? .off : .one
                }
                Spacer()
                circleButton(fills ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", label: fills ? "Fit video" : "Fill screen") {
                    fills.toggle()
                }
                circleButton("lock", label: "Lock controls") {
                    locked = true
                    Haptics.impact(.medium)
                }
                circleButton(isLandscape ? "rectangle.portrait.rotate" : "rectangle.landscape.rotate", label: "Rotate") {
                    OrientationController.rotate(to: isLandscape ? .portrait : .landscapeRight)
                    poke()
                }
            }
        }
        .foregroundStyle(.white)
    }

    private var optionsMenu: some View {
        Menu {
            Section("Playback Speed") {
                Picker("Speed", selection: Binding(get: { player.speed }, set: { player.speed = $0 })) {
                    ForEach(PlaybackSpeed.options, id: \.self) { value in
                        Text(PlaybackSpeed.label(value)).tag(value)
                    }
                }
            }
            if !subtitleOptions.isEmpty {
                Section("Subtitles") {
                    Button {
                        select(nil, characteristic: .legible)
                    } label: {
                        Label("Off", systemImage: selectedSubtitle == nil ? "checkmark" : "")
                    }
                    ForEach(subtitleOptions, id: \.displayName) { option in
                        Button {
                            select(option, characteristic: .legible)
                        } label: {
                            Label(option.displayName, systemImage: selectedSubtitle == option.displayName ? "checkmark" : "")
                        }
                    }
                }
            }
            if audioOptions.count > 1 {
                Section("Audio Track") {
                    ForEach(audioOptions, id: \.displayName) { option in
                        Button {
                            select(option, characteristic: .audible)
                        } label: {
                            Label(option.displayName, systemImage: selectedAudio == option.displayName ? "checkmark" : "")
                        }
                    }
                }
            }
            Section {
                Button {
                    captureFrame()
                } label: {
                    Label("Capture Frame", systemImage: "camera.viewfinder")
                }
                Button {
                    fills.toggle()
                } label: {
                    Label(fills ? "Fit to Screen" : "Fill Screen", systemImage: "aspectratio")
                }
                Button {
                    player.repeatMode = player.repeatMode == .one ? .off : .one
                } label: {
                    Label(player.repeatMode == .one ? "Stop Looping" : "Loop Video", systemImage: "repeat.1")
                }
                Button {
                    locked = true
                } label: {
                    Label("Lock Controls", systemImage: "lock")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 42, height: 42)
                .liquidGlass(in: Circle(), interactive: true)
        }
        .onTapGesture { poke() }
        .accessibilityLabel("Video options")
    }

    private var lockedOverlay: some View {
        VStack {
            Spacer()
            Button {
                locked = false
                Haptics.impact(.medium)
                poke()
            } label: {
                Label("Unlock", systemImage: "lock.open.fill")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .liquidGlass(in: Capsule(), interactive: true)
            }
            .foregroundStyle(.white)
            .opacity(controlsVisible ? 1 : 0.0001)
            .padding(.bottom, 30)
        }
    }

    private func skipIndicator(_ flash: SkipFlash) -> some View {
        HStack {
            if flash.forward { Spacer() }
            VStack(spacing: 6) {
                Image(systemName: flash.forward ? "goforward.10" : "gobackward.10")
                    .font(.system(size: 30, weight: .semibold))
                Text(flash.forward ? "+10 s" : "−10 s")
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(.white)
            .frame(width: 120, height: 120)
            .background(.ultraThinMaterial.opacity(0.6), in: Circle())
            .padding(.horizontal, 40)
            if !flash.forward { Spacer() }
        }
        .allowsHitTesting(false)
    }

    private var brightnessIndicator: some View {
        VStack(spacing: 8) {
            Image(systemName: "sun.max.fill")
            ProgressView(value: Double(brightness))
                .tint(.white)
                .frame(width: 120)
        }
        .foregroundStyle(.white)
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .allowsHitTesting(false)
    }

    private func circleButton(_ symbol: String, label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.selection()
            action()
            poke()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 42, height: 42)
                .contentTransition(.symbolEffect(.replace))
                .liquidGlass(in: Circle(), interactive: true)
        }
        .buttonStyle(PlayerPressButtonStyle())
        .accessibilityLabel(label)
    }

    private func transportButton(_ symbol: String, size: CGFloat, label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .frame(width: 52, height: 52)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlayerPressButtonStyle())
        .accessibilityLabel(label)
    }

    private func chip(_ title: String, symbol: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.selection()
            action()
            poke()
        } label: {
            Label(title, systemImage: symbol)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .foregroundStyle(active ? .black : .white)
                .background(active ? AnyShapeStyle(AppTheme.accent) : AnyShapeStyle(.clear), in: Capsule())
                .liquidGlass(in: Capsule(), interactive: true)
                .contentTransition(.numericText())
        }
        .buttonStyle(PlayerPressButtonStyle())
    }

    // MARK: Actions

    private func close() {
        hideTask?.cancel()
        dragOffset = 0
        VideoPlayback.shared.dismiss()
    }

    private func toggleControls() {
        controlsVisible.toggle()
        if controlsVisible { scheduleHide() }
    }

    private func poke() {
        controlsVisible = true
        scheduleHide()
    }

    private func flashUnlock() {
        controlsVisible = true
        scheduleHide()
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(3.2))
            guard !Task.isCancelled, player.isPlaying, scrub == nil else { return }
            controlsVisible = false
        }
    }

    private func skip(_ seconds: Double) {
        Haptics.impact(.light)
        let target = max(0, min(player.duration, player.position + seconds))
        player.seek(to: target)
        skipFlash = SkipFlash(forward: seconds > 0)
        let flash = skipFlash
        Task {
            try? await Task.sleep(for: .seconds(0.7))
            if skipFlash == flash { skipFlash = nil }
        }
    }

    private func loadMediaOptions() {
        guard let item = player.videoSurface?.currentItem else {
            subtitleOptions = []
            audioOptions = []
            return
        }
        let asset = item.asset
        Task {
            let legible = try? await asset.loadMediaSelectionGroup(for: .legible)
            let audible = try? await asset.loadMediaSelectionGroup(for: .audible)
            subtitleOptions = legible?.options ?? []
            audioOptions = audible?.options ?? []
            if let legible { selectedSubtitle = item.currentMediaSelection.selectedMediaOption(in: legible)?.displayName }
            if let audible { selectedAudio = item.currentMediaSelection.selectedMediaOption(in: audible)?.displayName }
        }
    }

    private func select(_ option: AVMediaSelectionOption?, characteristic: AVMediaCharacteristic) {
        guard let item = player.videoSurface?.currentItem else { return }
        Task {
            guard let group = try? await item.asset.loadMediaSelectionGroup(for: characteristic) else { return }
            item.select(option, in: group)
            if characteristic == .legible { selectedSubtitle = option?.displayName } else { selectedAudio = option?.displayName }
        }
    }

    private func captureFrame() {
        guard let item = player.videoSurface?.currentItem else { return }
        let generator = AVAssetImageGenerator(asset: item.asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let time = item.currentTime()
        nonisolated(unsafe) let frameGenerator = generator
        Task {
            guard let result = try? await frameGenerator.image(at: time) else { return }
            Haptics.notification(.success)
            capturedFrame = CapturedFrame(image: UIImage(cgImage: result.image))
        }
    }
}

private struct VideoScrubber: View {
    let position: Double
    let duration: Double
    @Binding var scrub: Double?
    let onCommit: (Double) -> Void
    let onChanging: () -> Void

    var body: some View {
        let safe = max(duration, 1)
        let fraction = min(max(position / safe, 0), 1)
        VStack(spacing: 6) {
            GeometryReader { geometry in
                let width = max(geometry.size.width, 1)
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.25))
                    Capsule().fill(AppTheme.accent).frame(width: width * fraction)
                    Circle()
                        .fill(.white)
                        .frame(width: scrub == nil ? 12 : 18, height: scrub == nil ? 12 : 18)
                        .offset(x: width * fraction - (scrub == nil ? 6 : 9))
                        .shadow(radius: 3)
                }
                .frame(height: scrub == nil ? 5 : 8)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            scrub = min(max(value.location.x / width, 0), 1) * safe
                            onChanging()
                        }
                        .onEnded { value in
                            let target = min(max(value.location.x / width, 0), 1) * safe
                            scrub = nil
                            onCommit(target)
                        }
                )
            }
            .frame(height: 26)
            .animation(.snappy(duration: 0.2), value: scrub == nil)
            HStack {
                Text(formatTime(position))
                Spacer()
                Text("-" + formatTime(max(0, duration - position)))
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.white.opacity(0.8))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Video position")
        .accessibilityValue(Text("\(formatTime(position)) of \(formatTime(duration))"))
        .accessibilityAdjustableAction { direction in
            onCommit(min(max(position + (direction == .increment ? 10 : -10), 0), safe))
        }
    }
}

private struct CapturedFrameSheet: View {
    let frame: VideoPlayerView.CapturedFrame
    let title: String
    @Environment(\.dismiss) private var dismiss
    @State private var saved = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Image(uiImage: frame.image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .padding(.horizontal)
                HStack(spacing: 12) {
                    Button {
                        UIImageWriteToSavedPhotosAlbum(frame.image, nil, nil, nil)
                        saved = true
                        Haptics.notification(.success)
                    } label: {
                        Label(saved ? "Saved" : "Save to Photos", systemImage: saved ? "checkmark" : "square.and.arrow.down")
                            .frame(maxWidth: .infinity)
                    }
                    .liquidGlassButton(prominent: true)
                    ShareLink(item: Image(uiImage: frame.image), preview: SharePreview(title, image: Image(uiImage: frame.image))) {
                        Label("Share", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                    }
                    .liquidGlassButton(prominent: false)
                }
                .padding(.horizontal)
                Spacer()
            }
            .padding(.top)
            .navigationTitle("Captured Frame")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct VideoSurface: UIViewRepresentable {
    let player: AVPlayer
    let fills: Bool
    let pipRequest: Int
    @Binding var pipPossible: Bool

    func makeCoordinator() -> Coordinator { Coordinator(pipPossible: $pipPossible) }

    func makeUIView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = fills ? .resizeAspectFill : .resizeAspect
        context.coordinator.attach(to: view.playerLayer)
        return view
    }

    func updateUIView(_ view: PlayerLayerView, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
        let gravity: AVLayerVideoGravity = fills ? .resizeAspectFill : .resizeAspect
        if view.playerLayer.videoGravity != gravity {
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.25)
            view.playerLayer.videoGravity = gravity
            CATransaction.commit()
        }
        if context.coordinator.lastPipRequest != pipRequest {
            context.coordinator.lastPipRequest = pipRequest
            context.coordinator.togglePictureInPicture()
        }
    }

    final class Coordinator: NSObject, AVPictureInPictureControllerDelegate {
        var lastPipRequest = 0
        private var pip: AVPictureInPictureController?
        private var observation: NSKeyValueObservation?
        private let pipPossible: Binding<Bool>

        init(pipPossible: Binding<Bool>) {
            self.pipPossible = pipPossible
        }

        func attach(to layer: AVPlayerLayer) {
            guard AVPictureInPictureController.isPictureInPictureSupported() else { return }
            let controller = AVPictureInPictureController(playerLayer: layer)
            controller?.canStartPictureInPictureAutomaticallyFromInline = true
            controller?.delegate = self
            pip = controller
            observation = controller?.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [pipPossible] controller, _ in
                let possible = controller.isPictureInPicturePossible
                DispatchQueue.main.async { pipPossible.wrappedValue = possible }
            }
        }

        func togglePictureInPicture() {
            guard let pip else { return }
            if pip.isPictureInPictureActive { pip.stopPictureInPicture() } else { pip.startPictureInPicture() }
        }
    }
}

private final class PlayerLayerView: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}
