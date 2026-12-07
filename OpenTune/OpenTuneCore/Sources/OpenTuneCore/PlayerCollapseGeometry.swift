import Foundation

/// Every visual property of the Now Playing ⇄ Mini Player transformation,
/// derived from one normalised progress value (0 = full screen, 1 = Mini
/// Player).
///
/// The model is pure: it takes the live container size and the Mini Player's
/// measured frames, and answers with frames, radii and opacities. Each
/// property follows its own curve, so the corner radius arrives early, the
/// artwork shrinks ahead of the surface, the controls leave in order and the
/// compact row only appears at the end — all phases of one gesture.
public struct PlayerCollapseGeometry: Sendable, Equatable {
    /// Layers of the expanded player that leave at different moments.
    public enum Layer: Sendable, CaseIterable {
        /// Seek bar, transport and the Lyrics / AirPlay / Queue row.
        case dock
        /// The line being sung, above the title.
        case lyricPreview
        /// Title row, and the body of the Lyrics and Queue panes.
        case metadata
        /// Close, source title and options.
        case header
        /// The artwork-derived wash behind the interface.
        case backdrop
    }

    /// Measurements the Mini Player is built from, used only when its live
    /// frame has not been reported yet.
    public struct CompactMetrics: Sendable, Equatable {
        public var stripHeight: CGFloat
        public var artworkSide: CGFloat
        public var artworkLeadingInset: CGFloat
        public var horizontalMargin: CGFloat
        public var bottomClearance: CGFloat

        public init(
            stripHeight: CGFloat,
            artworkSide: CGFloat,
            artworkLeadingInset: CGFloat,
            horizontalMargin: CGFloat,
            bottomClearance: CGFloat
        ) {
            self.stripHeight = stripHeight
            self.artworkSide = artworkSide
            self.artworkLeadingInset = artworkLeadingInset
            self.horizontalMargin = horizontalMargin
            self.bottomClearance = bottomClearance
        }
    }

    public let container: CGSize
    /// The Mini Player's frame, in the container's coordinate space.
    public let miniFrame: CGRect
    /// The Mini Player's artwork frame, in the container's coordinate space.
    public let miniArtworkFrame: CGRect
    public let progress: CGFloat

    /// Radius the surface takes on as soon as it leaves the screen edges.
    public static let floatingCornerRadius: CGFloat = 38

    public init(
        container: CGSize,
        measuredMiniFrame: CGRect,
        measuredMiniArtworkFrame: CGRect,
        fallback: CompactMetrics,
        progress: CGFloat
    ) {
        self.container = container
        self.progress = Self.clamp(progress)

        let bounds = CGRect(origin: .zero, size: container)
        let mini: CGRect
        if Self.isUsable(measuredMiniFrame, in: bounds) {
            mini = measuredMiniFrame
        } else {
            let width = max(container.width - fallback.horizontalMargin * 2, 1)
            mini = CGRect(
                x: fallback.horizontalMargin,
                y: max(container.height - fallback.bottomClearance - fallback.stripHeight, 0),
                width: width,
                height: min(fallback.stripHeight, max(container.height, 1))
            )
        }
        miniFrame = mini

        if measuredMiniArtworkFrame.width > 1,
           measuredMiniArtworkFrame.height > 1,
           mini.insetBy(dx: -1, dy: -1).contains(measuredMiniArtworkFrame) {
            miniArtworkFrame = measuredMiniArtworkFrame
        } else {
            let side = min(fallback.artworkSide, mini.height)
            miniArtworkFrame = CGRect(
                x: mini.minX + fallback.artworkLeadingInset,
                y: mini.midY - side / 2,
                width: side,
                height: side
            )
        }
    }

    /// A frame is a usable collapse target when it is a real rectangle that
    /// lies inside the container's lower half.
    private static func isUsable(_ frame: CGRect, in bounds: CGRect) -> Bool {
        frame.width > 1 && frame.height > 1
            && bounds.insetBy(dx: -1, dy: -1).contains(frame)
            && frame.minY >= bounds.midY
    }

    // MARK: - Gesture mapping

    /// Points of downward drag that map to a fully collapsed player: exactly
    /// the distance the surface's top edge travels, so the edge stays under
    /// the finger.
    public var travel: CGFloat { max(miniFrame.minY, 1) }

    public func progress(forTranslation translation: CGFloat) -> CGFloat {
        Self.clamp(translation / travel)
    }

    // MARK: - Surface

    /// The player surface, in container space.
    public var surfaceFrame: CGRect {
        let top = miniFrame.minY * progress
        let bottom = Self.lerp(container.height, miniFrame.maxY, Self.smoothstep(0, 0.55, progress))
        let inset = Self.smoothstep(0, 0.7, progress)
        let leading = miniFrame.minX * inset
        let trailing = (container.width - miniFrame.maxX) * inset
        return CGRect(
            x: leading,
            y: top,
            width: max(container.width - leading - trailing, 1),
            height: max(bottom - top, 1)
        )
    }

    /// Rises to a large continuous radius almost immediately, then settles
    /// into the Mini Player's capsule.
    public var surfaceCornerRadius: CGFloat {
        let early = Self.easeOut(progress / 0.12)
        let floating = Self.floatingCornerRadius * early
        let capsule = miniFrame.height / 2
        let radius = Self.lerp(floating, capsule, Self.smoothstep(0.4, 1, progress))
        let surface = surfaceFrame
        return min(radius, min(surface.width, surface.height) / 2)
    }

    /// Dimming of the app behind the surface. It only ever tints the live
    /// application; nothing opaque is drawn behind the player.
    public var scrimOpacity: CGFloat {
        0.28 * (1 - Self.smoothstep(0, 0.85, progress))
    }

    // MARK: - Artwork

    /// Where the artwork is drawn, in the expanded content's own coordinate
    /// space (whose origin is the surface's top edge and the container's
    /// leading edge).
    ///
    /// - Parameters:
    ///   - layout: the artwork's laid-out frame in the expanded content.
    ///   - pausedScale: the scale playback state applies about the centre, so
    ///     the morph starts from the frame that is really on screen.
    public func artworkFrame(layout: CGRect, pausedScale: CGFloat = 1) -> CGRect {
        guard layout.width > 1 else { return layout }
        let displayedSide = layout.width * pausedScale
        let displayed = CGRect(
            x: layout.midX - displayedSide / 2,
            y: layout.midY - displayedSide / 2,
            width: displayedSide,
            height: displayedSide
        )
        guard progress > 0 else { return displayed }

        let side = Self.lerp(displayed.width, miniArtworkFrame.width, artworkSizeFraction)
        let surface = surfaceFrame
        let restingX = surface.minX + (miniArtworkFrame.minX - miniFrame.minX)
        let restingY = miniArtworkFrame.minY - miniFrame.minY
        return CGRect(
            x: Self.lerp(displayed.minX, restingX, Self.smoothstep(0, 0.8, progress)),
            y: Self.lerp(displayed.minY, restingY, Self.smoothstep(0.22, 0.9, progress)),
            width: side,
            height: side
        )
    }

    /// The same frame in container space.
    public func artworkFrameInContainer(layout: CGRect, pausedScale: CGFloat = 1) -> CGRect {
        artworkFrame(layout: layout, pausedScale: pausedScale)
            .offsetBy(dx: 0, dy: surfaceFrame.minY)
    }

    /// Shrinks ahead of the surface: most of the size is gone by the midpoint.
    public var artworkSizeFraction: CGFloat {
        1 - pow(1 - progress, 2.2)
    }

    public func artworkCornerRadius(expanded: CGFloat, compact: CGFloat) -> CGFloat {
        Self.lerp(expanded, compact, progress)
    }

    public var artworkShadowOpacity: CGFloat {
        1 - Self.smoothstep(0, 0.5, progress)
    }

    // MARK: - Content

    public func opacity(of layer: Layer) -> CGFloat {
        switch layer {
        case .dock: return 1 - Self.smoothstep(0, 0.26, progress)
        case .lyricPreview: return 1 - Self.smoothstep(0.04, 0.32, progress)
        case .metadata: return 1 - Self.smoothstep(0.1, 0.42, progress)
        case .header: return 1 - Self.smoothstep(0.22, 0.52, progress)
        case .backdrop: return 1 - pow(Self.clamp((progress - 0.2) / 0.8), 1.6)
        }
    }

    /// Upward travel of what sits under the artwork, so the title and the
    /// controls follow the shrinking artwork instead of being left behind.
    public var lowerContentLift: CGFloat {
        container.height * 0.22 * Self.smoothstep(0, 0.5, progress)
    }

    /// Glass under the wash: present once the wash starts to thin, and handed
    /// back to the Mini Player's own glass over the last stretch.
    public var glassOpacity: CGFloat {
        Self.smoothstep(0.12, 0.3, progress) * (1 - Self.smoothstep(0.9, 1, progress))
    }

    /// The Mini Player's title and controls, visible only near the end.
    public var compactContentOpacity: CGFloat {
        Self.smoothstep(0.74, 0.97, progress)
    }

    // MARK: - Math

    public static func clamp(_ value: CGFloat) -> CGFloat {
        min(max(value, 0), 1)
    }

    public static func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat {
        a + (b - a) * clamp(t)
    }

    public static func smoothstep(_ edge0: CGFloat, _ edge1: CGFloat, _ x: CGFloat) -> CGFloat {
        guard edge1 > edge0 else { return x >= edge1 ? 1 : 0 }
        let t = clamp((x - edge0) / (edge1 - edge0))
        return t * t * (3 - 2 * t)
    }

    public static func easeOut(_ x: CGFloat) -> CGFloat {
        let t = clamp(x)
        return 1 - (1 - t) * (1 - t)
    }
}

/// How a released drag settles.
public enum PlayerCollapseSettle: Sendable, Equatable {
    case collapse
    case expand

    /// - Parameters:
    ///   - progress: where the gesture was released.
    ///   - velocity: release velocity in progress units per second (positive
    ///     is toward the Mini Player).
    public static func resolve(progress: CGFloat, velocity: CGFloat) -> PlayerCollapseSettle {
        if velocity < -0.35 { return .expand }
        if velocity > 1.1 { return .collapse }
        return progress + velocity * 0.18 > 0.5 ? .collapse : .expand
    }

    /// Initial velocity for a spring from `progress` to `target`, in the
    /// spring's own unit (fractions of the remaining distance per second), so
    /// the completion continues at the speed the finger left it.
    public static func springVelocity(progress: CGFloat, target: CGFloat, velocity: CGFloat) -> CGFloat {
        let delta = target - progress
        guard abs(delta) > 0.001 else { return 0 }
        return min(max(velocity / delta, -4), 16)
    }
}
