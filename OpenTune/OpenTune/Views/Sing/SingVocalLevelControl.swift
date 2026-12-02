import OpenTuneCore
import SwiftUI

/// The floating vertical capsule Sing control that lives in the lyrics pane.
/// Matches the tall rounded pill with a translucent upper track, bright white
/// filled lower portion, and a mic + sparkles icon inside the fill.
struct SingVocalLevelControl: View {
    @EnvironmentObject private var player: Player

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
        switch player.singState {
        case .ready where player.singStemsActive:
            verticalSlider
        case .separating(let progress):
            separatingPill(progress: progress)
        case .failed(let error):
            failedPill(error: error)
        case .ready:
            inactivePill(
                accessibilityLabel: "Turn on Sing",
                accessibilityHint: "Activates separated vocals so you can adjust vocal level"
            ) {
                player.activateSingStemsForCurrentSong()
            }
        case .notSeparated:
            switch player.singEligibility {
            case .eligible:
                inactivePill(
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

    private func inactivePill(
        accessibilityLabel: String,
        accessibilityHint: String,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            ZStack(alignment: .bottom) {
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(0.10))
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5)
                    )
                singIcon(foreground: Color.white.opacity(0.45))
                    .padding(.bottom, 10)
            }
            .frame(width: pillWidth, height: pillHeight)
            .shadow(color: .black.opacity(0.10), radius: 6, y: 2)
        }
        .buttonStyle(.plain)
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
        ZStack {
            Capsule(style: .continuous)
                .fill(Color.white.opacity(0.22))
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5)
                )
            VStack(spacing: 8) {
                ProgressView()
                    .tint(.white)
                Text("\(Int((progress * 100).rounded()))%")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.88))
            }
        }
        .frame(width: pillWidth, height: pillHeight)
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
            ZStack {
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(0.22))
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(Color.red.opacity(0.45), lineWidth: 1)
                    )
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color.white)
            }
            .frame(width: pillWidth, height: pillHeight)
        }
        .buttonStyle(.plain)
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
