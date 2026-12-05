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
    @State private var scrubPosition: Double?

    private var artworkURL: String? { player.current?.thumbnailUrl }
    private var activeTint: Color {
        if artworkColors, let dominantTint {
            return dominantTint
        }
        return AppTheme.accent
    }

    var body: some View {
        ZStack {
            backdrop

            VStack(spacing: 0) {
                header
                    .padding(.horizontal, AppSpacing.lg)
                    .padding(.top, AppSpacing.sm)
                    .padding(.bottom, verticalSizeClass == .compact ? AppSpacing.sm : AppSpacing.md)

                if verticalSizeClass == .compact {
                    landscapeContent
                } else {
                    portraitContent
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .preferredColorScheme(.dark)
        .task(id: artworkURL) {
            await loadBackdrop(for: artworkURL)
        }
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
                        .opacity(0.42)
                        .transition(.opacity)
                }

                if artworkColors, let dominantTint {
                    LinearGradient(
                        stops: [
                            .init(color: dominantTint.opacity(0.32), location: 0),
                            .init(color: dominantTint.opacity(0.14), location: 0.45),
                            .init(color: Color.black.opacity(0.88), location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .transition(.opacity)
                }

                LinearGradient(
                    stops: [
                        .init(color: Color.black.opacity(0.45), location: 0),
                        .init(color: Color.black.opacity(0.62), location: 0.5),
                        .init(color: Color.black.opacity(0.86), location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
        .ignoresSafeArea()
        .adaptiveAnimation(.easeInOut(duration: 0.45), value: artworkURL, reduceMotion: reduceMotion)
    }

    private func loadBackdrop(for urlString: String?) async {
        guard let urlString else {
            blurredArtwork = nil
            dominantTint = nil
            return
        }
        async let blurred = BlurredArtworkCache.shared.image(for: urlString)
        async let tint = ArtworkColorExtractor.shared.dominantColor(forArtwork: urlString)
        let (resolvedImage, resolvedTint) = await (blurred, tint)
        guard !Task.isCancelled else { return }
        blurredArtwork = resolvedImage
        dominantTint = resolvedTint
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: AppSpacing.sm) {
            HStack(spacing: 8) {
                Image(systemName: "car.fill")
                    .font(.system(size: 14, weight: .semibold))
                Text("Car Mode")
                    .font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(.white.opacity(0.86))
            .padding(.horizontal, 14)
            .frame(height: 44)
            .liquidGlass(in: Capsule())
            .accessibilityElement(children: .combine)

            Spacer(minLength: 0)

            Button {
                Haptics.selection()
                dismiss()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .bold))
                    Text("Close")
                        .font(.headline.weight(.semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 20)
                .frame(minWidth: 52, minHeight: 52)
                .contentShape(Capsule())
                .liquidGlass(in: Capsule(), interactive: true)
            }
            .buttonStyle(CarPressButtonStyle(reduceMotion: reduceMotion))
            .accessibilityLabel("Close Car Now Playing")
            .accessibilityIdentifier("car-now-playing-close")
        }
    }

    // MARK: - Layouts

    private var portraitContent: some View {
        GeometryReader { geo in
            let maxArtwork = min(max(geo.size.height * 0.34, 156), min(geo.size.width - 64, 280))

            VStack(spacing: 0) {
                Spacer(minLength: AppSpacing.xs)

                artworkCard(side: maxArtwork)

                Spacer(minLength: AppSpacing.md)

                trackMetadata(alignment: .center)
                    .padding(.horizontal, AppSpacing.lg)

                Spacer(minLength: AppSpacing.md)

                CarProgressBar(scrub: $scrubPosition)
                    .padding(.horizontal, AppSpacing.lg)

                Spacer(minLength: AppSpacing.lg)

                primaryTransportControls

                Spacer(minLength: AppSpacing.md)

                secondaryControls
                    .padding(.horizontal, AppSpacing.lg)

                Spacer(minLength: AppSpacing.md)
            }
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var landscapeContent: some View {
        GeometryReader { geo in
            let artSide = min(max(geo.size.height - 32, 140), min(geo.size.width * 0.36, 260))

            HStack(spacing: AppSpacing.xl) {
                artworkCard(side: artSide)

                VStack(spacing: AppSpacing.md) {
                    trackMetadata(alignment: .leading)

                    CarProgressBar(scrub: $scrubPosition)

                    primaryTransportControls

                    secondaryControls
                }
                .frame(maxWidth: 460)
            }
            .padding(.horizontal, AppSpacing.xl)
            .padding(.bottom, AppSpacing.md)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Artwork & Metadata

    private func artworkCard(side: CGFloat) -> some View {
        Artwork(url: artworkURL, size: Art.player, corner: AppRadius.xl)
            .frame(width: side, height: side)
            .overlay(
                RoundedRectangle(cornerRadius: AppRadius.xl, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
            )
            .shadow(color: activeTint.opacity(0.28), radius: 24, y: 10)
            .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
            .accessibilityLabel(
                player.current.map { Text("Album artwork for \($0.title) by \($0.artist)") }
                    ?? Text("Album artwork")
            )
    }

    private func trackMetadata(alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 6) {
            Text(player.current?.title ?? String(localized: "Nothing Playing"))
                .font(.title.weight(.bold))
                .tracking(-0.3)
                .foregroundStyle(.white)
                .multilineTextAlignment(alignment == .center ? .center : .leading)
                .lineLimit(2)
                .minimumScaleFactor(0.75)

            if let song = player.current, !song.artist.isEmpty {
                HStack(spacing: 6) {
                    if song.isExplicit == true {
                        Image(systemName: "e.square.fill")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.72))
                            .accessibilityLabel("Explicit")
                    }
                    Text(song.artist)
                        .font(.title3.weight(.medium))
                        .foregroundStyle(.white.opacity(0.76))
                        .lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: alignment == .center ? .center : .leading)
    }

    // MARK: - Transport Controls

    private var primaryTransportControls: some View {
        LiquidGlassContainer(spacing: 24) {
            HStack(spacing: 24) {
                Button {
                    Haptics.selection()
                    player.previous()
                } label: {
                    Image(systemName: "backward.fill")
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 72, height: 72)
                        .contentShape(Circle())
                        .liquidGlass(in: Circle(), interactive: true)
                }
                .buttonStyle(CarPressButtonStyle(reduceMotion: reduceMotion))
                .accessibilityLabel("Previous track")
                .accessibilityIdentifier("car-now-playing-previous")

                Button {
                    Haptics.impact(.medium)
                    player.toggle()
                } label: {
                    Group {
                        if player.isBuffering && !player.isPlaying {
                            ProgressView()
                                .controlSize(.large)
                                .tint(.black)
                        } else {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 38, weight: .bold))
                                .contentTransition(.symbolEffect(.replace))
                        }
                    }
                    .foregroundStyle(.black)
                    .frame(width: 96, height: 96)
                    .background(.white, in: Circle())
                    .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
                    .contentShape(Circle())
                }
                .buttonStyle(CarPressButtonStyle(scale: 0.92, reduceMotion: reduceMotion))
                .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
                .accessibilityValue(player.isBuffering && !player.isPlaying ? Text("Loading") : Text(""))
                .accessibilityIdentifier("car-now-playing-play-pause")

                Button {
                    Haptics.selection()
                    player.next()
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 72, height: 72)
                        .contentShape(Circle())
                        .liquidGlass(in: Circle(), interactive: true)
                }
                .buttonStyle(CarPressButtonStyle(reduceMotion: reduceMotion))
                .accessibilityLabel("Next track")
                .accessibilityIdentifier("car-now-playing-next")
            }
        }
    }

    private var secondaryControls: some View {
        let currentSong = player.current
        let isLiked = currentSong.map { library.isLiked($0) } ?? false
        let repeatActive = player.repeatMode != .off

        return LiquidGlassContainer(spacing: 14) {
            HStack(spacing: 14) {
                carSecondaryButton(
                    systemImage: "shuffle",
                    isActive: player.shuffled,
                    label: "Shuffle",
                    value: player.shuffled ? player.shuffleMode.title : String(localized: "Off"),
                    id: "car-now-playing-shuffle"
                ) {
                    player.toggleShuffle()
                }

                carSecondaryButton(
                    systemImage: isLiked ? "heart.fill" : "heart",
                    isActive: isLiked,
                    activeColor: AppTheme.accent,
                    label: isLiked ? "Unlike" : "Like",
                    value: isLiked ? String(localized: "Liked") : String(localized: "Not liked"),
                    id: "car-now-playing-like"
                ) {
                    if let song = currentSong {
                        library.toggleLike(song)
                    }
                }
                .disabled(currentSong == nil)
                .opacity(currentSong == nil ? 0.45 : 1)

                carSecondaryButton(
                    systemImage: player.repeatMode == .one ? "repeat.1" : "repeat",
                    isActive: repeatActive,
                    label: "Repeat",
                    value: player.repeatMode.rawValue,
                    id: "car-now-playing-repeat"
                ) {
                    player.repeatMode = player.repeatMode.next
                }
            }
        }
    }

    private func carSecondaryButton(
        systemImage: String,
        isActive: Bool,
        activeColor: Color? = nil,
        label: LocalizedStringKey,
        value: String,
        id: String,
        action: @escaping () -> Void
    ) -> some View {
        let tintColor = activeColor ?? activeTint
        return Button {
            Haptics.selection()
            action()
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(isActive ? tintColor : .white.opacity(0.88))
                .frame(maxWidth: .infinity)
                .frame(height: 56)
                .contentShape(Capsule())
                .liquidGlass(
                    in: Capsule(),
                    tint: isActive ? tintColor.opacity(0.24) : nil,
                    interactive: true
                )
        }
        .buttonStyle(CarPressButtonStyle(reduceMotion: reduceMotion))
        .accessibilityLabel(label)
        .accessibilityValue(Text(value))
        .accessibilityIdentifier(id)
    }
}

// MARK: - Progress Bar

private struct CarProgressBar: View {
    @PlayerHandle private var player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Binding var scrub: Double?

    var body: some View {
        ProgressReader { progress in
            track(position: progress.position, duration: progress.duration)
        }
    }

    private func track(position: Double, duration: Double) -> some View {
        let activePosition = scrub ?? position
        let safeDuration = max(duration, 1)
        let fraction = min(max(activePosition / safeDuration, 0), 1)
        let isScrubbing = scrub != nil
        let barHeight: CGFloat = isScrubbing ? 12 : 8

        return VStack(spacing: 8) {
            GeometryReader { geo in
                let width = max(geo.size.width, 1)
                ZStack(alignment: .leading) {
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(0.22))
                        .frame(height: barHeight)

                    Rectangle()
                        .fill(.white)
                        .frame(width: width * fraction, height: barHeight)
                }
                .frame(height: barHeight)
                .clipShape(Capsule())
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if scrub == nil { Haptics.selection() }
                            let clamped = min(max(value.location.x / width, 0), 1)
                            scrub = clamped * safeDuration
                        }
                        .onEnded { value in
                            let clamped = min(max(value.location.x / width, 0), 1)
                            let target = clamped * safeDuration
                            Haptics.selection()
                            player.seek(to: target)
                            scrub = nil
                        }
                )
            }
            .frame(height: 32)
            .adaptiveAnimation(.spring(response: 0.25, dampingFraction: 0.82), value: isScrubbing, reduceMotion: reduceMotion)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Playback position")
            .accessibilityValue(Text(String(localized: "\(formatTime(activePosition)) of \(formatTime(duration))")))
            .accessibilityAdjustableAction { direction in
                let delta: Double = direction == .increment ? 10 : -10
                let target = min(max(position + delta, 0), safeDuration)
                player.seek(to: target)
            }

            HStack {
                Text(formatTime(activePosition))
                Spacer()
                Text("-" + formatTime(max(0, duration - activePosition)))
            }
            .font(.subheadline.weight(.medium).monospacedDigit())
            .foregroundStyle(.white.opacity(isScrubbing ? 1.0 : 0.72))
            .accessibilityHidden(true)
        }
        .padding(.horizontal, AppSpacing.md)
        .padding(.vertical, AppSpacing.sm)
        .liquidGlass(in: RoundedRectangle(cornerRadius: AppRadius.lg, style: .continuous))
    }
}

// MARK: - Press Feedback

private struct CarPressButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.94
    var reduceMotion: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1)
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.78), value: configuration.isPressed)
    }
}
