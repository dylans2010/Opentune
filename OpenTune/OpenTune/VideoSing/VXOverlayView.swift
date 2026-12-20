import SwiftUI
import UIKit

enum VXSessionPhase: Equatable {
    case idle
    case countdown(Int)
    case recording
    case paused
    case finishing
    case awaitingSave
    case saving

    var isActivelyRecording: Bool { self == .recording || self == .paused }
    var blocksInteraction: Bool {
        switch self {
        case .countdown, .finishing, .awaitingSave, .saving: return true
        default: return false
        }
    }
}

@MainActor
final class VXSessionModel: ObservableObject {
    @Published var content: VXOverlayContent
    @Published var phase: VXSessionPhase = .idle
    @Published var elapsed: TimeInterval = 0
    @Published var errorMessage: String?
    @Published var cameraUnavailable = false
    @Published var cameraPermissionDenied = false
    let progress: PlaybackProgress

    var isRecording: Bool { phase.isActivelyRecording }
    var isPaused: Bool { phase == .paused }
    var isSaving: Bool { phase == .saving || phase == .finishing }

    init(content: VXOverlayContent, progress: PlaybackProgress) {
        self.content = content
        self.progress = progress
    }
}

struct VXOverlayView: View {
    @ObservedObject var model: VXSessionModel
    @ObservedObject var progress: PlaybackProgress
    let onClose: () -> Void
    let onTapPrimary: () -> Void
    let onLongPressPrimary: () -> Void
    let onSaveDecision: (Bool) -> Void
    @State private var lyricAnchorPosition: Double = 0
    @State private var lyricAnchorDate = Date()

    var body: some View {
        GeometryReader { geo in
            let s = min(
                geo.size.width / VXOverlayMetrics.referenceWidth,
                geo.size.height / VXOverlayMetrics.referenceHeight
            )
            ZStack {
                bottomWash(size: geo.size, s: s)
                lyricsAndSongInfo(size: geo.size, s: s)
                vocalSlider(size: geo.size, s: s)
                topChrome(size: geo.size, s: s)
                bottomControls(size: geo.size, s: s)
                countdownOverlay(size: geo.size, s: s)
                statusOverlay(s: s)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        .onAppear {
            lyricAnchorPosition = progress.position
            lyricAnchorDate = Date()
        }
        .onChange(of: progress.position) { _, newValue in
            lyricAnchorPosition = newValue
            lyricAnchorDate = Date()
        }
        .preferredColorScheme(.dark)
        .alert(
            "Save to Photos?",
            isPresented: Binding(
                get: { model.phase == .awaitingSave },
                set: { _ in }
            )
        ) {
            Button("Save") { onSaveDecision(true) }
            Button("Try Again") { onSaveDecision(false) }
        } message: {
            Text("Would you like to save this Video Sing session to your Photo Library?")
        }
    }

    private func bottomWash(size: CGSize, s: CGFloat) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            LinearGradient(
                stops: [
                    .init(color: Color(uiColor: model.content.tint).opacity(0), location: 0),
                    .init(color: Color(uiColor: model.content.tint).opacity(0.32), location: 0.30),
                    .init(color: .black.opacity(0.52), location: 0.66),
                    .init(color: .black.opacity(0.82), location: 1),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: size.height * 0.60)
        }
        .allowsHitTesting(false)
    }

    private func lyricsAndSongInfo(size: CGSize, s: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer()
                .frame(height: size.height * VXOverlayMetrics.songRowTopFraction)
            songRow(s: s)
            lyricsStack(s: s)
                .padding(.top, 22 * s)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, VXOverlayMetrics.horizontalPadding * s)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
    }

    private func songRow(s: CGFloat) -> some View {
        HStack(spacing: 12 * s) {
            Group {
                if let artwork = model.content.artwork {
                    Image(uiImage: artwork)
                        .resizable()
                        .scaledToFill()
                } else {
                    Color.white.opacity(0.16)
                }
            }
            .frame(width: VXOverlayMetrics.artworkSide * s, height: VXOverlayMetrics.artworkSide * s)
            .clipShape(RoundedRectangle(cornerRadius: VXOverlayMetrics.artworkCorner * s, style: .continuous))

            VStack(alignment: .leading, spacing: 1 * s) {
                Text(model.content.songTitle)
                    .font(.system(size: 16 * s, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(model.content.artistName)
                    .font(.system(size: 14 * s, weight: .regular))
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }

    private func lyricsStack(s: CGFloat) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: model.phase != .recording)) { timeline in
            let positionMs = livePositionMs(at: timeline.date)
            let durationMs = Int64(progress.duration * 1000)
            let lines = model.content.lines
            let active = VXOverlayState.activeIndex(
                content: model.content,
                positionMs: positionMs,
                durationMs: durationMs
            )
            let opacities: [CGFloat] = [1.0, 0.62, 0.36]
            let end = min(lines.count, active + VXOverlayMetrics.lyricMaxLines)
            VStack(alignment: .leading, spacing: 10 * s) {
                if lines.indices.contains(active) {
                    ForEach(active..<end, id: \.self) { index in
                        lyricLine(index: index, active: active, positionMs: positionMs, opacity: opacities[min(index - active, opacities.count - 1)], s: s)
                            .transition(.asymmetric(
                                insertion: .opacity.combined(with: .move(edge: .bottom)),
                                removal: .opacity.combined(with: .move(edge: .top))
                            ))
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(.easeInOut(duration: 0.28), value: active)
        }
    }

    private func lyricLine(index: Int, active: Int, positionMs: Int64, opacity: CGFloat, s: CGFloat) -> some View {
        let line = model.content.lines[index]
        let isActive = index == active
        let reveal = isActive
            ? VXOverlayState.revealProgress(content: model.content, index: index, positionMs: positionMs)
            : 1
        return ZStack(alignment: .leading) {
            if isActive, reveal < 1 {
                Text(line.text)
                    .foregroundStyle(.white.opacity(0.38))
                Text(line.text)
                    .foregroundStyle(.white)
                    .mask(alignment: .leading) {
                        GeometryReader { geo in
                            Rectangle()
                                .frame(width: geo.size.width * reveal)
                        }
                    }
            } else {
                Text(line.text)
                    .foregroundStyle(.white.opacity(opacity))
            }
        }
        .font(.system(size: VXOverlayMetrics.lyricFontSize * s, weight: .bold))
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func livePositionMs(at date: Date) -> Int64 {
        let advancing = model.phase == .recording
        let delta = advancing ? min(max(date.timeIntervalSince(lyricAnchorDate), 0), 0.35) : 0
        return Int64((lyricAnchorPosition + delta) * 1000)
    }

    /// Shows the existing Sing vocal-level slider inside the camera screen so
    /// the vocal level can be adjusted without leaving Video Sing.
    private func vocalSlider(size: CGSize, s: CGFloat) -> some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                SingVocalLevelControl(chromeTint: .white)
                    .padding(.trailing, max(14 * s, 16))
            }
            .padding(.bottom, max(120 * s, size.height * 0.16))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func topChrome(size: CGSize, s: CGFloat) -> some View {
        VStack(spacing: 0) {
            ZStack {
                if model.isRecording {
                    timerPill(s: s)
                }
                HStack {
                    Button {
                        onClose()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 15 * s, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 36 * s, height: 36 * s)
                            .background(Color.black.opacity(0.28), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(model.phase == .saving || model.phase == .finishing)
                    .opacity(model.phase == .saving || model.phase == .finishing ? 0.4 : 1)
                    .accessibilityLabel("Close Sing Camera")
                    Spacer()
                }
                .padding(.leading, 16 * s)
            }
            .padding(.top, size.height * VXOverlayMetrics.timerTopFraction)
            Spacer(minLength: 0)
        }
    }

    private func timerPill(s: CGFloat) -> some View {
        HStack(spacing: 7 * s) {
            if model.isPaused {
                Image(systemName: "pause.fill")
                    .font(.system(size: 10 * s, weight: .bold))
                    .foregroundStyle(.white)
            } else {
                Circle()
                    .fill(Color(red: 0.98, green: 0.22, blue: 0.24))
                    .frame(width: 9 * s, height: 9 * s)
            }
            Text(VXOverlayState.timerText(model.elapsed))
                .font(.system(size: 15 * s, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 16 * s)
        .frame(height: 30 * s)
        .background(Color.black.opacity(0.34), in: Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(model.isPaused ? "Recording paused" : "Recording time")
        .accessibilityValue(VXOverlayState.timerText(model.elapsed))
    }

    private func countdownOverlay(size: CGSize, s: CGFloat) -> some View {
        Group {
            if case .countdown(let value) = model.phase {
                VStack(spacing: 8 * s) {
                    Text("Get ready")
                        .font(.system(size: 18 * s, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.82))
                    Text("\(value)")
                        .font(.system(size: 104 * s, weight: .heavy, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white)
                        .contentTransition(.numericText())
                        .id(value)
                        .transition(.scale(scale: 0.7).combined(with: .opacity))
                }
                .padding(.horizontal, 34 * s)
                .padding(.vertical, 24 * s)
                .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 28 * s, style: .continuous))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .animation(.spring(response: 0.32, dampingFraction: 0.78), value: value)
                .allowsHitTesting(false)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Recording starts in \(value)")
            }
        }
    }

    private func bottomControls(size: CGSize, s: CGFloat) -> some View {
        VStack(spacing: 8 * s) {
            Spacer(minLength: 0)
            controlHint(s: s)
            recordButton(s: s)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, max(30 * s, size.height * VXOverlayMetrics.bottomControlFraction))
    }

    @ViewBuilder
    private func controlHint(s: CGFloat) -> some View {
        switch model.phase {
        case .idle:
            Text("Tap to start from the beginning")
                .font(.system(size: 12 * s, weight: .medium))
                .foregroundStyle(.white.opacity(0.78))
                .padding(.horizontal, 12 * s)
                .frame(height: 24 * s)
                .background(Color.black.opacity(0.28), in: Capsule())
        case .recording:
            Text("Tap to pause · Hold to stop")
                .font(.system(size: 12 * s, weight: .semibold))
                .foregroundStyle(.white.opacity(0.86))
                .padding(.horizontal, 12 * s)
                .frame(height: 24 * s)
                .background(Color.black.opacity(0.28), in: Capsule())
        case .paused:
            Text("Paused · Tap to resume · Hold to stop")
                .font(.system(size: 12 * s, weight: .semibold))
                .foregroundStyle(.white.opacity(0.86))
                .padding(.horizontal, 12 * s)
                .frame(height: 24 * s)
                .background(Color.black.opacity(0.28), in: Capsule())
        default:
            EmptyView()
        }
    }

    private func recordButton(s: CGFloat) -> some View {
        let isDisabled = model.phase.blocksInteraction || model.cameraUnavailable || model.cameraPermissionDenied
        return ZStack {
            Circle()
                .fill(Color.black.opacity(0.24))
                .overlay(
                    Circle()
                        .strokeBorder(Color.white.opacity(0.72), lineWidth: 3 * s)
                )
                .frame(width: VXOverlayMetrics.recordButtonSide * s, height: VXOverlayMetrics.recordButtonSide * s)

            Circle()
                .fill(Color.red.opacity(model.phase == .finishing || model.phase == .saving ? 0.5 : 1))
                .frame(width: 50 * s, height: 50 * s)
                .overlay {
                    switch model.phase {
                    case .recording:
                        HStack(spacing: 5 * s) {
                            RoundedRectangle(cornerRadius: 2 * s, style: .continuous)
                                .fill(Color.white)
                                .frame(width: 5 * s, height: 18 * s)
                            RoundedRectangle(cornerRadius: 2 * s, style: .continuous)
                                .fill(Color.white)
                                .frame(width: 5 * s, height: 18 * s)
                        }
                    case .paused:
                        Image(systemName: "play.fill")
                            .font(.system(size: 20 * s, weight: .bold))
                            .foregroundStyle(.white)
                            .offset(x: 1.5 * s)
                    default:
                        EmptyView()
                    }
                }
        }
        .frame(width: 80 * s, height: 80 * s)
        .contentShape(Circle())
        .onTapGesture {
            guard !isDisabled else { return }
            onTapPrimary()
        }
        .onLongPressGesture(minimumDuration: 0.65, maximumDistance: 40) {
            guard !isDisabled else { return }
            Haptics.impact(.medium)
            onLongPressPrimary()
        }
        .opacity(isDisabled ? 0.55 : 1)
        .allowsHitTesting(!isDisabled)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(accessibilityRecordLabel)
        .accessibilityHint(accessibilityRecordHint)
        .accessibilityAction {
            guard !isDisabled else { return }
            onTapPrimary()
        }
        .accessibilityAction(named: "Stop recording") {
            guard !isDisabled else { return }
            onLongPressPrimary()
        }
        .accessibilityIdentifier("vx-record")
    }

    private var accessibilityRecordLabel: String {
        switch model.phase {
        case .idle: return "Start recording"
        case .countdown: return "Starting soon"
        case .recording: return "Pause recording"
        case .paused: return "Resume recording"
        case .finishing, .awaitingSave: return "Finishing recording"
        case .saving: return "Saving recording"
        }
    }

    private var accessibilityRecordHint: String {
        switch model.phase {
        case .recording, .paused:
            return "Tap to play or pause. Press and hold to stop the session."
        case .idle:
            return "Starts the song from the beginning after a three second countdown."
        default:
            return ""
        }
    }

    @ViewBuilder
    private func statusOverlay(s: CGFloat) -> some View {
        if model.isSaving {
            pill(text: String(localized: "Saving to Photos…"), showsSpinner: true, s: s)
        } else if model.cameraPermissionDenied {
            messageCard(
                text: String(localized: "Camera access is needed to record yourself singing. Allow it in Settings."),
                s: s
            )
        } else if model.cameraUnavailable {
            messageCard(
                text: String(localized: "The front camera is not available right now."),
                s: s
            )
        } else if let error = model.errorMessage {
            messageCard(text: error, s: s)
        }
    }

    private func pill(text: String, showsSpinner: Bool, s: CGFloat) -> some View {
        HStack(spacing: 8 * s) {
            if showsSpinner {
                ProgressView()
                    .controlSize(.small)
                    .tint(.white)
            }
            Text(text)
                .font(.system(size: 14 * s, weight: .semibold))
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 16 * s)
        .frame(height: 40 * s)
        .background(Color.black.opacity(0.55), in: Capsule())
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func messageCard(text: String, s: CGFloat) -> some View {
        VStack(spacing: 14 * s) {
            Text(text)
                .font(.system(size: 15 * s, weight: .medium))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
            Button("Close") {
                onClose()
            }
            .font(.system(size: 15 * s, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 22 * s)
            .padding(.vertical, 10 * s)
            .background(Color.white.opacity(0.18), in: Capsule())
        }
        .padding(22 * s)
        .frame(maxWidth: 300 * s)
        .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 20 * s, style: .continuous))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 24 * s)
    }
}
