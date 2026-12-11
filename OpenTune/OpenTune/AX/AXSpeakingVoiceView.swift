import OpenTuneCore
import SwiftUI

struct AXSpeakingVoiceView: View {
    enum Style {
        case compact
        case banner
        case takeover
    }

    let style: Style

    @ObservedObject private var coordinator = DJVoicePlaybackCoordinator.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(style: Style = .banner) {
        self.style = style
    }

    private var visible: Bool {
        guard DJVoiceSettings.voiceVisualization else { return false }
        switch style {
        case .takeover: return coordinator.isExclusiveNarration
        case .compact, .banner: return coordinator.voiceState == .speaking
        }
    }

    var body: some View {
        Group {
            if visible {
                switch style {
                case .compact:
                    compactContent
                        .transition(.opacity.combined(with: .scale(scale: 0.8)))
                case .banner:
                    bannerContent
                        .transition(.asymmetric(
                            insertion: .opacity.combined(with: .move(edge: .top)).combined(with: .scale(scale: 0.94)),
                            removal: .opacity.combined(with: .scale(scale: 0.94))
                        ))
                case .takeover:
                    takeoverContent
                        .transition(.opacity)
                }
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.8), value: visible)
    }

    private var compactContent: some View {
        HStack(alignment: .center, spacing: 2.5) {
            ForEach(0..<3, id: \.self) { index in
                Capsule()
                    .fill(AppTheme.intelligenceGradient)
                    .frame(width: 3, height: barHeight(for: index, maxHeight: 12))
            }
        }
        .frame(height: 14)
        .animation(reduceMotion ? nil : .linear(duration: 0.09), value: coordinator.speakingLevel)
        .accessibilityLabel("DJ is speaking")
    }

    private var bannerContent: some View {
        HStack(spacing: AppSpacing.sm) {
            waveform
                .frame(width: 26, height: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text("DJ")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(AppTheme.intelligenceGradient)
                if DJVoiceSettings.narrationCaptions, let caption = coordinator.currentNarrationText, !caption.isEmpty {
                    Text(DJSegmentPlanner.plain(caption))
                        .font(.caption2)
                        .foregroundStyle(AppTheme.subtle)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, AppSpacing.sm)
        .padding(.vertical, AppSpacing.xs)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(
            Capsule().strokeBorder(AppTheme.intelligenceGradient.opacity(0.5), lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            DJVoiceSettings.narrationCaptions && coordinator.currentNarrationText?.isEmpty == false
                ? "DJ is speaking: \(DJSegmentPlanner.plain(coordinator.currentNarrationText ?? ""))"
                : "DJ is speaking"
        )
    }

    /// Full-player takeover: while the DJ speaks the music is fully paused, so
    /// the voice is the only thing happening — a dimmed stage, big metered
    /// waveform and the line being said. Hit-testing stays off so the player
    /// remains dismissible and a manual play takes control back.
    private var takeoverContent: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .overlay(Color.black.opacity(0.45))
            VStack(spacing: AppSpacing.md) {
                HStack(alignment: .center, spacing: 5) {
                    ForEach(0..<7, id: \.self) { index in
                        Capsule()
                            .fill(AppTheme.intelligenceColors[index % AppTheme.intelligenceColors.count])
                            .frame(width: 5, height: barHeight(for: index, maxHeight: 44))
                    }
                }
                .frame(height: 48)
                .animation(reduceMotion ? nil : .linear(duration: 0.09), value: coordinator.speakingLevel)
                Text("DJ")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(AppTheme.intelligenceGradient)
                if DJVoiceSettings.narrationCaptions, let caption = coordinator.currentNarrationText, !caption.isEmpty {
                    Text(DJSegmentPlanner.plain(caption))
                        .font(.callout)
                        .foregroundStyle(.white.opacity(0.85))
                        .multilineTextAlignment(.center)
                        .lineLimit(4)
                        .padding(.horizontal, AppSpacing.xl)
                        .transition(.opacity)
                }
                Text("Music paused")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.5))
            }
            .padding(AppSpacing.xl)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("DJ is speaking — music paused")
    }

    private var waveform: some View {
        HStack(alignment: .center, spacing: 2.5) {
            ForEach(0..<5, id: \.self) { index in
                Capsule()
                    .fill(AppTheme.intelligenceColors[index % AppTheme.intelligenceColors.count])
                    .frame(width: 3, height: barHeight(for: index, maxHeight: 16))
            }
        }
        .animation(reduceMotion ? nil : .linear(duration: 0.09), value: coordinator.speakingLevel)
    }

    private func barHeight(for index: Int, maxHeight: CGFloat) -> CGFloat {
        guard !reduceMotion else { return maxHeight * 0.6 }
        let level = CGFloat(min(1, max(0, coordinator.speakingLevel)))
        let phases: [CGFloat] = [0.55, 1.0, 0.72, 0.9, 0.62]
        let phase = phases[index % phases.count]
        return 4 + (maxHeight - 4) * max(0.18, level * phase)
    }
}
