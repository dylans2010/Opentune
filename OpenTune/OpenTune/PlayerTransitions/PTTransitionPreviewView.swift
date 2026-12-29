import OpenTuneCore
import SwiftUI

/// A miniature Listenify player that runs the real transition renderer with
/// the selected style. Dragging vertically scrubs the transition.
struct PTTransitionPreviewView: View {
    @ObservedObject var engine: PTPreviewEngine
    let artworkURL: String?
    let songTitle: String
    let songArtist: String
    let expandingStyle: PTTransitionStyle
    let collapsingStyle: PTTransitionStyle
    let customization: PTTransitionCustomization

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var miniFrame: CGRect = .zero
    @State private var miniArtworkFrame: CGRect = .zero
    @State private var dragBaseProgress: CGFloat?
    @State private var isDragging = false

    private let space = "pt.preview.space"

    private var activeStyle: PTTransitionStyle {
        switch engine.activePhase {
        case .collapsing, .collapsed:
            return collapsingStyle
        default:
            return expandingStyle
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let container = proxy.size
            let fallbackMini = CGRect(
                x: 12,
                y: max(container.height - 62, 8),
                width: max(container.width - 24, 1),
                height: 52
            )
            let mini = miniFrame.width > 1 && miniFrame.height > 1 ? miniFrame : fallbackMini
            let artwork = miniArtworkFrame.width > 1
                ? miniArtworkFrame
                : CGRect(x: mini.minX + 10, y: mini.midY - 17, width: 34, height: 34)

            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 0, style: .continuous)
                    .fill(Color.black.opacity(0.01))

                PTTransitionSurface(
                    progress: engine.progress,
                    container: container,
                    safeAreaBottom: 0,
                    miniFrame: mini,
                    miniArtworkFrame: artwork,
                    style: PTTransitionRegistry.resolvedStyle(activeStyle, customization: customization),
                    customization: customization,
                    reduceMotion: reduceMotion,
                    reduceTransparency: reduceTransparency,
                    interactionPoint: nil,
                    velocity: engine.velocity,
                    albumColor: AppTheme.accent,
                    usesCompactAccessory: true,
                    expanded: PTPreviewExpandedPlayer(
                        artworkURL: artworkURL,
                        title: songTitle,
                        artist: songArtist,
                        space: space
                    ),
                    compact: PTPreviewMiniPlayer(
                        artworkURL: artworkURL,
                        title: songTitle,
                        artist: songArtist,
                        space: space,
                        onMiniFrame: { frame in
                            if !isDragging, frame.width > 1 { miniFrame = frame }
                        },
                        onArtworkFrame: { frame in
                            if frame.width > 1 { miniArtworkFrame = frame }
                        }
                    )
                )
            }
            .coordinateSpace(.named(space))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 6, coordinateSpace: .local)
                    .onChanged { value in
                        if dragBaseProgress == nil {
                            dragBaseProgress = engine.progress
                        }
                        isDragging = true
                        let base = dragBaseProgress ?? engine.progress
                        let travel = max(container.height * 0.52, 1)
                        engine.scrub(to: base + value.translation.height / travel)
                    }
                    .onEnded { value in
                        isDragging = false
                        dragBaseProgress = nil
                        let travel = max(container.height * 0.52, 1)
                        let predicted = value.predictedEndTranslation.height / travel
                        let speed = PTTransitionPreferences.shared.customization.speed
                        if value.translation.height > 70 || predicted > 0.85 {
                            engine.collapse(speed: speed)
                        } else {
                            engine.expand(speed: speed)
                        }
                    }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Transition preview")
            .accessibilityValue(engine.isExpanded ? "Expanded player" : "Mini player")
            .accessibilityAdjustableAction { direction in
                let speed = PTTransitionPreferences.shared.customization.speed
                switch direction {
                case .increment: engine.expand(speed: speed)
                case .decrement: engine.collapse(speed: speed)
                @unknown default: break
                }
            }
        }
    }
}

/// Album art for the preview: the playing song's artwork when there is one,
/// otherwise a locally drawn gradient tile (never a network request).
struct PTSampleArtwork: View {
    let url: String?

    var body: some View {
        if let url, !url.isEmpty {
            Artwork(url: url, size: Art.player, corner: 12)
        } else {
            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.34, green: 0.18, blue: 0.58),
                        Color(red: 0.86, green: 0.25, blue: 0.44),
                        Color(red: 0.97, green: 0.60, blue: 0.26),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Image(systemName: "music.note")
                    .font(.system(size: 54, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
            }
        }
    }
}

private struct PTPreviewMiniPlayer: View {
    let artworkURL: String?
    let title: String
    let artist: String
    let space: String
    let onMiniFrame: (CGRect) -> Void
    let onArtworkFrame: (CGRect) -> Void

    var body: some View {
        HStack(spacing: 8) {
            PTSampleArtwork(url: artworkURL)
                .frame(width: 34, height: 34)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .opacity(0)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(space)) } action: { frame in
                    onArtworkFrame(frame)
                }
                .padding(.leading, 4)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                Text(artist)
                    .font(.caption2)
                    .opacity(0.7)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Image(systemName: "play.fill")
                .font(.footnote.weight(.bold))
            Image(systemName: "forward.fill")
                .font(.footnote.weight(.bold))
                .padding(.trailing, 4)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(Capsule(style: .continuous))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(space)) } action: { frame in
            onMiniFrame(frame)
        }
    }
}

private struct PTPreviewExpandedPlayer: View {
    let artworkURL: String?
    let title: String
    let artist: String
    let space: String

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.12, green: 0.10, blue: 0.19),
                    Color(red: 0.22, green: 0.12, blue: 0.30),
                    Color(red: 0.07, green: 0.07, blue: 0.10),
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(spacing: 0) {
                HStack {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(Color.white.opacity(0.12)))
                    Spacer()
                    Text("Now Playing")
                        .font(.footnote.weight(.semibold))
                    Spacer()
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(Color.white.opacity(0.12)))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .padding(.top, 16)
                .playerCollapseFade(.header)

                Spacer(minLength: 0)

                PTSampleArtwork(url: artworkURL)
                    .frame(width: 186, height: 186)
                    .playerCollapsingArtwork(pausedScale: 1, corner: 12, morphs: true)

                Spacer(minLength: 0)

                VStack(spacing: 3) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(artist)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(1)
                }
                .padding(.horizontal, 24)
                .playerCollapseFade(.metadata)

                VStack(spacing: 12) {
                    Capsule()
                        .fill(Color.white.opacity(0.22))
                        .frame(height: 4)
                        .overlay(alignment: .leading) {
                            Capsule()
                                .fill(Color.white.opacity(0.85))
                                .frame(width: 92, height: 4)
                        }
                        .padding(.horizontal, 30)
                    HStack(spacing: 36) {
                        Image(systemName: "backward.fill")
                        Image(systemName: "pause.fill")
                            .font(.title2)
                        Image(systemName: "forward.fill")
                    }
                    .font(.body)
                    .foregroundStyle(.white)
                }
                .padding(.top, 14)
                .padding(.bottom, 20)
                .playerCollapseFade(.dock)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
