import OpenTuneCore
import SwiftUI

struct SingVocalLevelControl: View {
    @EnvironmentObject private var player: Player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var chromeTint: Color = .white
    var contentOnChromeTint: Color = Color.black.opacity(0.75)
    var onOpenSingSettings: (() -> Void)? = nil

    @State private var dragLevel: Double?
    @State private var lastSentLevel: Double = -1
    @State private var lastSentTime: TimeInterval = 0

    private let pillWidth: CGFloat = 40
    private let pillHeight: CGFloat = 94

    private var activeLevel: Double {
        dragLevel ?? player.singVocalLevel
    }

    private var usesListenifyEngine: Bool { SingBackendAuthorization.shared.isListenifyEnabled }

    private var isSingActiveOrReady: Bool {
        if player.singStemsActive { return true }
        if case .ready = player.singState { return true }
        return false
    }

    private var canUseListenifySlider: Bool {
        switch player.singEligibility {
        case .noSong, .unavailableWithCleanMusic:
            return false
        case .eligible, .streamOnly, .localFileUnavailable:
            return true
        }
    }

    var body: some View {
        Group {
            if usesListenifyEngine, canUseListenifySlider {
                // The native engine activates in one tap: a clear Sing button with
                // progress while it starts. Vocal balance lives in Sing Settings
                // and the context menu, so nobody has to guess what a drag does.
                switch player.singState {
                case .failed(let error):
                    failedPill(error: error)
                case .separating(let progress):
                    if progress > 0 {
                        separatingPill(progress: progress)
                    } else {
                        preparingPill
                    }
                default:
                    singTogglePill
                }
            } else {
                legacyControl
            }
        }
        .adaptiveAnimation(.spring(response: 0.3, dampingFraction: 0.85), value: player.singStemsActive, reduceMotion: reduceMotion)
    }

    @ViewBuilder
    private var legacyControl: some View {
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
                case .noSong, .streamOnly, .localFileUnavailable, .unavailableWithCleanMusic:
                    EmptyView()
                }
            }
        }
    }

    private var singIsOn: Bool {
        player.singStemsActive || player.singState == .ready
    }

    private var singTogglePill: some View {
        Button {
            Haptics.selection()
            if singIsOn {
                player.disableSingForCurrentSong()
            } else {
                player.activateSingStemsForCurrentSong()
            }
        } label: {
            HStack(spacing: 6) {
                singIcon(foreground: chromeTint)
                Text(singIsOn ? "Sing On" : "Sing")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(chromeTint)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .frame(height: 40)
        }
        .buttonStyle(.plain)
        .liquidGlass(
            in: Capsule(),
            tint: singIsOn ? chromeTint.opacity(0.32) : chromeTint.opacity(0.14),
            interactive: true
        )
        .contextMenu {
            Button {
                Haptics.selection()
                player.setSingVocalLevel(0)
                if !singIsOn { player.activateSingStemsForCurrentSong() }
            } label: {
                Label("Instrumental (No Vocals)", systemImage: "waveform")
            }
            Button {
                Haptics.selection()
                player.setSingVocalLevel(1)
                if !singIsOn { player.activateSingStemsForCurrentSong() }
            } label: {
                Label("Original Vocals", systemImage: "music.microphone")
            }
            Divider()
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
                    Label("Sing Settings…", internalSymbol: .sing)
                }
            }
        }
        .accessibilityLabel(singIsOn ? "Turn off Sing" : "Turn on Sing")
        .accessibilityHint(singIsOn ? "Plays the original vocals again" : "Removes the vocals so you hear the instrumental")
        .accessibilityValue(singIsOn ? "On" : "Off")
    }

    private var preparingPill: some View {
        HStack(spacing: 6) {
            ProgressView()
                .controlSize(.mini)
                .tint(chromeTint)
            Text("Starting…")
                .font(.caption.weight(.semibold))
                .foregroundStyle(chromeTint)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .liquidGlass(in: Capsule(), tint: chromeTint.opacity(0.16), interactive: false)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Starting Sing")
    }

    private var verticalSlider: some View {
        let clamped = min(max(activeLevel, 0), 1)
        return GeometryReader { geo in
            let height = geo.size.height
            let fillHeight = max(0, min(height, height * clamped))
            let iconIsOnFill = fillHeight > 22

            ZStack(alignment: .bottom) {
                Capsule(style: .continuous)
                    .fill(chromeTint.opacity(0.24))

                Rectangle()
                    .fill(chromeTint)
                    .frame(height: fillHeight)
                    .animation(nil, value: dragLevel)

                singIcon(foreground: iconIsOnFill ? contentOnChromeTint : chromeTint)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.bottom, 10)
                    .animation(nil, value: dragLevel)
            }
            .clipShape(Capsule(style: .continuous))
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(chromeTint.opacity(0.18), lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
            .contentShape(Capsule(style: .continuous))
            .onTapGesture {
                Haptics.selection()
                if isSingActiveOrReady {
                    player.disableSingForCurrentSong()
                } else {
                    player.activateSingStemsForCurrentSong()
                }
            }
            .gesture(
                DragGesture(minimumDistance: 6)
                    .onChanged { value in
                        if dragLevel == nil {
                            Haptics.selection()
                            lastSentLevel = player.singVocalLevel
                            lastSentTime = 0
                            if usesListenifyEngine, !player.singStemsActive {
                                player.activateSingStemsForCurrentSong()
                            }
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
                    Label("Sing Settings…", internalSymbol: .sing)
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
            singIcon(foreground: isPrepared ? chromeTint.opacity(0.84) : chromeTint.opacity(0.50))
                .frame(width: pillWidth, height: pillWidth)
        }
        .buttonStyle(.plain)
        .liquidGlass(
            in: Capsule(),
            tint: isPrepared ? chromeTint.opacity(0.16) : nil,
            interactive: true
        )
        .contextMenu {
            if let onOpenSingSettings {
                Button {
                    onOpenSingSettings()
                } label: {
                    Label("Sing Settings…", internalSymbol: .sing)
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
                .tint(chromeTint)
            Text("\(Int((progress * 100).rounded()))%")
                .font(.caption2.weight(.semibold).monospacedDigit())
                .foregroundStyle(chromeTint.opacity(0.88))
        }
        .padding(.horizontal, 10)
        .frame(height: pillWidth)
        .liquidGlass(in: Capsule(), tint: chromeTint.opacity(0.16), interactive: false)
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
                .foregroundStyle(chromeTint)
                .frame(width: pillWidth, height: pillWidth)
        }
        .buttonStyle(.plain)
        .liquidGlass(in: Capsule(), tint: Color.red.opacity(0.28), interactive: true)
        .accessibilityLabel(error.localizedDescription)
    }

    private func singIcon(foreground: Color) -> some View {
        Image(internalSymbol: .sing)
            .symbolRenderingMode(.multicolor)
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(foreground)
            .accessibilityHidden(true)
    }

    private var vocalLevelText: String {
        if player.singVocalLevel <= 0 { return "Off" }
        if player.singVocalLevel >= 1 { return "Full" }
        return "\(Int((player.singVocalLevel * 100).rounded()))%"
    }
}
