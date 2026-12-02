import OpenTuneCore
import SwiftUI

/// The floating Sing control that lives in the lyrics pane.
/// Shows a compact Liquid Glass button when Sing is off, and expands into
/// a vertical vocal-level slider with the mic + sparkles icon pinned at the
/// bottom when Sing is active.
struct SingVocalLevelControl: View {
    @EnvironmentObject private var player: Player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var onOpenSingSettings: (() -> Void)? = nil

    @State private var dragLevel: Double?
    @State private var lastSentLevel: Double = -1
    @State private var lastSentTime: TimeInterval = 0

    private let pillWidth: CGFloat = 40
    private let pillHeight: CGFloat = 94

    private var activeLevel: Double {
        dragLevel ?? player.singVocalLevel
    }

    var body: some View {
        Group {
            switch player.singState {
            case .ready where player.singStemsActive:
                verticalSlider
            case .separating(let progress):
                separatingPill(progress: progress)
            case .failed(let error):
                failedPill(error: error)
            case .ready:
                compactButton(
                    isPrepared: true,
                    accessibilityLabel: "Turn on Sing",
                    accessibilityHint: "Activates separated vocals so you can adjust vocal level"
                ) {
                    player.activateSingStemsForCurrentSong()
                }
            case .notSeparated:
                switch player.singEligibility {
                case .eligible:
                    compactButton(
                        isPrepared: false,
                        accessibilityLabel: "Prepare Sing",
                        accessibilityHint: "Separates vocals on this device so you can sing along"
                    ) {
                        player.separateVocalsForCurrentSong()
                    }
                case .noSong, .streamOnly, .localFileUnavailable:
                    EmptyView()
                }
            }
        }
        .adaptiveAnimation(.spring(response: 0.3, dampingFraction: 0.85), value: player.singStemsActive, reduceMotion: reduceMotion)
    }

    private var verticalSlider: some View {
        let clamped = min(max(activeLevel, 0), 1)
        return GeometryReader { geo in
            let height = geo.size.height
            let fillHeight = max(0, min(height, height * clamped))
            let iconIsOnWhite = fillHeight > 22

            ZStack(alignment: .bottom) {
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(0.24))

                Rectangle()
                    .fill(Color.white)
                    .frame(height: fillHeight)
                    .animation(nil, value: dragLevel)

                singIcon(foreground: iconIsOnWhite ? Color.black.opacity(0.75) : Color.white)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.bottom, 10)
                    .animation(nil, value: dragLevel)
            }
            .clipShape(Capsule(style: .continuous))
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
            .contentShape(Capsule(style: .continuous))
            .onTapGesture {
                Haptics.selection()
                player.disableSingForCurrentSong()
            }
            .gesture(
                DragGesture(minimumDistance: 6)
                    .onChanged { value in
                        if dragLevel == nil {
                            Haptics.selection()
                            lastSentLevel = player.singVocalLevel
                            lastSentTime = 0
                        }
                        let fraction = 1.0 - (value.location.y / max(height, 1))
                        let next = min(max(Double(fraction), 0), 1)
                        var transaction = Transaction()
                        transaction.disablesAnimations = true
                        withTransaction(transaction) {
                            dragLevel = next
                        }
                        let now = Date.timeIntervalSinceReferenceDate
                        if abs(next - lastSentLevel) >= 0.02, now - lastSentTime >= 0.03 {
                            lastSentLevel = next
                            lastSentTime = now
                            player.setSingVocalLevel(next)
                        }
                    }
                    .onEnded { value in
                        let fraction = 1.0 - (value.location.y / max(height, 1))
                        let next = min(max(Double(fraction), 0), 1)
                        player.setSingVocalLevel(next)
                        lastSentLevel = -1
                        lastSentTime = 0
                        dragLevel = nil
                    }
            )
        }
        .frame(width: pillWidth, height: pillHeight)
        .contextMenu {
            Button {
                Haptics.selection()
                player.disableSingForCurrentSong()
            } label: {
                Label("Play Original Mix", systemImage: "arrow.uturn.backward")
            }
            if let onOpenSingSettings {
                Button {
                    onOpenSingSettings()
                } label: {
                    Label("Sing Settings…", systemImage: "slider.horizontal.3")
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Vocals level")
        .accessibilityHint("Tap to turn off Sing, or drag to adjust vocal level")
        .accessibilityValue(vocalLevelText)
        .accessibilityAdjustableAction { direction in
            let delta = direction == .increment ? 0.1 : -0.1
            let next = min(max(player.singVocalLevel + delta, 0), 1)
            player.setSingVocalLevel(next)
        }
    }

    private func compactButton(
        isPrepared: Bool,
        accessibilityLabel: String,
        accessibilityHint: String,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            singIcon(foreground: isPrepared ? Color.white.opacity(0.84) : Color.white.opacity(0.50))
                .frame(width: pillWidth, height: pillWidth)
        }
        .buttonStyle(.plain)
        .liquidGlass(
            in: Capsule(),
            tint: isPrepared ? Color.white.opacity(0.16) : nil,
            interactive: true
        )
        .contextMenu {
            if let onOpenSingSettings {
                Button {
                    onOpenSingSettings()
                } label: {
                    Label("Sing Settings…", systemImage: "slider.horizontal.3")
                }
            }
        }
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint(accessibilityHint)
    }

    private func separatingPill(progress: Double) -> some View {
        HStack(spacing: 5) {
            ProgressView()
                .controlSize(.mini)
                .tint(.white)
            Text("\(Int((progress * 100).rounded()))%")
                .font(.caption2.weight(.semibold).monospacedDigit())
                .foregroundStyle(Color.white.opacity(0.88))
        }
        .padding(.horizontal, 10)
        .frame(height: pillWidth)
        .liquidGlass(in: Capsule(), tint: Color.white.opacity(0.16), interactive: false)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Preparing vocals")
        .accessibilityValue("\(Int((progress * 100).rounded())) percent")
    }

    private func failedPill(error: SingError) -> some View {
        Button {
            Haptics.selection()
            if case .modelNotReady = error, let onOpenSingSettings {
                onOpenSingSettings()
            } else {
                player.separateVocalsForCurrentSong()
            }
        } label: {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(width: pillWidth, height: pillWidth)
        }
        .buttonStyle(.plain)
        .liquidGlass(in: Capsule(), tint: Color.red.opacity(0.28), interactive: true)
        .accessibilityLabel(error.localizedDescription)
    }

    private func singIcon(foreground: Color) -> some View {
        ZStack {
            Image(systemName: "mic.fill")
                .font(.system(size: 15, weight: .semibold))
                .rotationEffect(.degrees(35))
            Image(systemName: "sparkles")
                .font(.system(size: 9, weight: .semibold))
                .offset(x: -8, y: -7)
        }
        .foregroundStyle(foreground)
        .accessibilityHidden(true)
    }

    private var vocalLevelText: String {
        if player.singVocalLevel <= 0 { return "Off" }
        if player.singVocalLevel >= 1 { return "Full" }
        return "\(Int((player.singVocalLevel * 100).rounded()))%"
    }
}
