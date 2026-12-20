import SwiftUI
import UIKit

@MainActor
final class VXSessionModel: ObservableObject {
    @Published var content: VXOverlayContent
    @Published var isRecording = false
    @Published var isSaving = false
    @Published var elapsed: TimeInterval = 0
    @Published var errorMessage: String?
    @Published var cameraUnavailable = false
    @Published var cameraPermissionDenied = false
    let progress: PlaybackProgress

    init(content: VXOverlayContent, progress: PlaybackProgress) {
        self.content = content
        self.progress = progress
    }
}

struct VXOverlayView: View {
    @ObservedObject var model: VXSessionModel
    @ObservedObject var progress: PlaybackProgress
    let onClose: () -> Void
    let onToggleRecording: () -> Void

    var body: some View {
        GeometryReader { geo in
            let s = geo.size.width / VXOverlayMetrics.referenceWidth
            ZStack {
                bottomWash(size: geo.size, s: s)
                lyricsAndSongInfo(size: geo.size, s: s)
                topChrome(size: geo.size, s: s)
                bottomControls(size: geo.size, s: s)
                statusOverlay(s: s)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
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
        let positionMs = Int64(progress.position * 1000)
        let durationMs = Int64(progress.duration * 1000)
        let active = VXOverlayState.activeIndex(
            content: model.content,
            positionMs: positionMs,
            durationMs: durationMs
        )
        let opacities: [CGFloat] = [1.0, 0.62, 0.36]
        let lines = model.content.lines
        let end = min(lines.count, active + VXOverlayMetrics.lyricMaxLines)
        return VStack(alignment: .leading, spacing: 10 * s) {
            if lines.indices.contains(active) {
                ForEach(active..<end, id: \.self) { index in
                    Text(lines[index].text)
                        .font(.system(size: VXOverlayMetrics.lyricFontSize * s, weight: .bold))
                        .foregroundStyle(.white.opacity(opacities[min(index - active, opacities.count - 1)]))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .animation(.easeInOut(duration: 0.22), value: active)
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
            Circle()
                .fill(Color(red: 0.98, green: 0.22, blue: 0.24))
                .frame(width: 9 * s, height: 9 * s)
            Text(VXOverlayState.timerText(model.elapsed))
                .font(.system(size: 15 * s, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 16 * s)
        .frame(height: 30 * s)
        .background(Color.black.opacity(0.34), in: Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Recording time")
        .accessibilityValue(VXOverlayState.timerText(model.elapsed))
    }

    private func bottomControls(size: CGSize, s: CGFloat) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            Button {
                guard !model.isSaving else { return }
                onToggleRecording()
            } label: {
                ZStack {
                    Circle()
                        .fill(Color.black.opacity(0.24))
                        .overlay(
                            Circle()
                                .strokeBorder(Color.white.opacity(0.72), lineWidth: 3 * s)
                        )
                        .frame(width: VXOverlayMetrics.recordButtonSide * s, height: VXOverlayMetrics.recordButtonSide * s)

                    if model.isRecording {
                        RoundedRectangle(cornerRadius: 6 * s, style: .continuous)
                            .fill(Color.red)
                            .frame(width: 26 * s, height: 26 * s)
                    } else {
                        Circle()
                            .fill(Color.red)
                            .frame(width: 50 * s, height: 50 * s)
                    }
                }
                .frame(width: 80 * s, height: 80 * s)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(model.isSaving || model.cameraUnavailable || model.cameraPermissionDenied)
            .opacity(model.isSaving ? 0.5 : 1)
            .accessibilityLabel(model.isRecording ? "Stop recording" : "Start recording")
            .accessibilityIdentifier("vx-record")
        }
        .padding(.bottom, max(30 * s, size.height * VXOverlayMetrics.bottomControlFraction))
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
