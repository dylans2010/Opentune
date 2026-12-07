import OpenTuneCore
import SwiftUI
import UIKit

struct NowPlayingCarView: View {
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @AppStorage("appearance.artworkColors") private var artworkColors = true

    @State private var blurredArtwork: UIImage?
    @State private var dominantTint: Color?

    private var artworkURL: String? { player.current?.thumbnailUrl }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, AppSpacing.md)
                .padding(.top, AppSpacing.sm)

            if verticalSizeClass == .compact {
                landscapeBody
            } else {
                portraitBody
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { backdrop }
        .preferredColorScheme(.dark)
        .task(id: artworkURL) { await loadBackdrop(for: artworkURL) }
        .accessibilityAction(.escape) { dismiss() }
        .accessibilityIdentifier("car-now-playing-view")
    }

    // MARK: - Backdrop

    private var backdrop: some View {
        ZStack {
            Color.black
            if !reduceTransparency {
                if let blurredArtwork {
                    Image(uiImage: blurredArtwork)
                        .resizable()
                        .scaledToFill()
                        .opacity(0.36)
                        .transition(.opacity)
                }
                if artworkColors, let dominantTint {
                    LinearGradient(
                        colors: [dominantTint.opacity(0.28), .black.opacity(0.88)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .transition(.opacity)
                }
                Color.black.opacity(0.55)
            }
        }
        .ignoresSafeArea()
        .adaptiveAnimation(.easeInOut(duration: 0.4), value: artworkURL, reduceMotion: reduceMotion)
    }

    private func loadBackdrop(for urlString: String?) async {
        guard let urlString else {
            blurredArtwork = nil
            dominantTint = nil
            return
        }
        async let blurred = BlurredArtworkCache.shared.image(for: urlString)
        async let tint = ArtworkColorExtractor.shared.dominantColor(forArtwork: urlString)
        let (image, tintColor) = await (blurred, tint)
        guard !Task.isCancelled else { return }
        blurredArtwork = image
        dominantTint = tintColor
    }

    // MARK: - Header

    private var header: some View {
        ZStack {
            if !DJSession.shared.isActive, let source = player.playbackSource, source != .dj {
                PlaybackSourceButton(source: source) {
                    dismiss()
                }
                .padding(.horizontal, 56)
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "car.fill")
                        .font(.caption.weight(.semibold))
                    Text("Car Mode")
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(.white.opacity(0.85))
                .padding(.horizontal, 12)
                .frame(height: 36)
                .liquidGlass(in: Capsule())
            }

            HStack {
                Button {
                    Haptics.selection()
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                        .liquidGlass(in: Circle(), interactive: true)
                }
                .accessibilityLabel("Close Car Now Playing")
                .accessibilityIdentifier("car-now-playing-close")

                Spacer(minLength: 0)
            }
        }
    }

    // MARK: - Layouts

    private var portraitBody: some View {
        VStack(spacing: AppSpacing.lg) {
            Spacer(minLength: AppSpacing.xs)

            artwork(side: 230)

            metadata(alignment: .center)

            Spacer(minLength: AppSpacing.xs)

            controlsDock
        }
        .padding(.horizontal, AppSpacing.lg)
        .padding(.bottom, AppSpacing.lg)
        .frame(maxWidth: 480, maxHeight: .infinity)
    }

    private var landscapeBody: some View {
        HStack(spacing: AppSpacing.xl) {
            artwork(side: 210)

            VStack(spacing: AppSpacing.md) {
                metadata(alignment: .leading)
                controlsDock
            }
            .frame(maxWidth: 420)
        }
        .padding(.horizontal, AppSpacing.xl)
        .padding(.vertical, AppSpacing.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Artwork & Metadata

    private func artwork(side: CGFloat) -> some View {
        Artwork(url: artworkURL, size: Art.player, corner: AppRadius.xl)
            .frame(width: side, height: side)
            .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
            .accessibilityLabel(
                player.current.map { Text("Album artwork for \($0.title) by \($0.artist)") }
                    ?? Text("Album artwork")
            )
    }

    private func metadata(alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 4) {
            Text(player.current?.title ?? String(localized: "Nothing Playing"))
                .font(.title2.weight(.bold))
                .foregroundStyle(.white)
                .multilineTextAlignment(alignment == .center ? .center : .leading)
                .lineLimit(2)

            if let song = player.current, !song.artist.isEmpty {
                HStack(spacing: 5) {
                    if song.isExplicit == true {
                        Image(systemName: "e.square.fill")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.7))
                            .accessibilityLabel("Explicit")
                    }
                    Text(song.artist)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: alignment == .center ? .center : .leading)
    }

    // MARK: - Unified Controls Dock

    private var controlsDock: some View {
        VStack(spacing: AppSpacing.md) {
            CarProgressBar()

            HStack(spacing: 24) {
                Button {
                    Haptics.selection()
                    player.previous()
                } label: {
                    Image(systemName: "backward.fill")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 56, height: 56)
                        .contentShape(Circle())
                }
                .accessibilityLabel("Previous track")
                .accessibilityIdentifier("car-now-playing-previous")

                Button {
                    Haptics.impact(.medium)
                    player.toggle()
                } label: {
                    Group {
                        if player.isBuffering && !player.isPlaying {
                            ProgressView().tint(.black)
                        } else {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 28, weight: .bold))
                                .contentTransition(.symbolEffect(.replace))
                        }
                    }
                    .foregroundStyle(.black)
                    .frame(width: 72, height: 72)
                    .background(.white, in: Circle())
                    .contentShape(Circle())
                }
                .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
                .accessibilityIdentifier("car-now-playing-play-pause")

                Button {
                    Haptics.selection()
                    player.next()
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 56, height: 56)
                        .contentShape(Circle())
                }
                .accessibilityLabel("Next track")
                .accessibilityIdentifier("car-now-playing-next")
            }

            secondaryRow
        }
        .padding(.horizontal, AppSpacing.md)
        .padding(.vertical, AppSpacing.md)
        .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.xl, style: .continuous))
    }

    private var secondaryRow: some View {
        let currentSong = player.current
        let isLiked = currentSong.map { library.isLiked($0) } ?? false
        let repeatActive = player.repeatMode != .off

        return HStack {
            secondaryButton("shuffle", active: player.shuffled, label: "Shuffle", id: "car-now-playing-shuffle") {
                ShuffleModePresenter.shared.activate(for: player)
            }

            Spacer()

            secondaryButton(
                isLiked ? "heart.fill" : "heart",
                active: isLiked,
                tint: AppTheme.accent,
                label: isLiked ? "Unlike" : "Like",
                id: "car-now-playing-like"
            ) {
                if let song = currentSong { library.toggleLike(song) }
            }
            .disabled(currentSong == nil)
            .opacity(currentSong == nil ? 0.45 : 1)

            Spacer()

            secondaryButton(
                player.repeatMode == .one ? "repeat.1" : "repeat",
                active: repeatActive,
                label: "Repeat",
                id: "car-now-playing-repeat"
            ) {
                player.repeatMode = player.repeatMode.next
            }
        }
        .padding(.horizontal, AppSpacing.sm)
    }

    private func secondaryButton(
        _ systemImage: String,
        active: Bool,
        tint: Color = AppTheme.accent,
        label: LocalizedStringKey,
        id: String,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(active ? tint : .white.opacity(0.72))
                .frame(width: 48, height: 40)
                .contentShape(Capsule())
        }
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }
}

// MARK: - Progress Bar

private struct CarProgressBar: View {
    @PlayerHandle private var player
    @State private var scrub: Double?

    var body: some View {
        ProgressReader { progress in
            let active = scrub ?? progress.position
            let duration = max(progress.duration, 1)
            let fraction = min(max(active / duration, 0), 1)

            VStack(spacing: 4) {
                GeometryReader { geo in
                    let width = max(geo.size.width, 1)
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.22))
                        Rectangle()
                            .fill(.white)
                            .frame(width: width * fraction)
                    }
                    .frame(height: scrub == nil ? 6 : 9)
                    .clipShape(Capsule())
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                if scrub == nil { Haptics.selection() }
                                scrub = min(max(value.location.x / width, 0), 1) * duration
                            }
                            .onEnded { value in
                                let target = min(max(value.location.x / width, 0), 1) * duration
                                Haptics.selection()
                                player.seek(to: target)
                                scrub = nil
                            }
                    )
                }
                .frame(height: 22)

                HStack {
                    Text(formatTime(active))
                    Spacer()
                    Text("-" + formatTime(max(0, progress.duration - active)))
                }
                .font(.caption.weight(.medium).monospacedDigit())
                .foregroundStyle(.white.opacity(scrub == nil ? 0.7 : 1))
            }
        }
    }
}
