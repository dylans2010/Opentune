import Foundation

public struct PlayerCollapseGeometry: Sendable, Equatable {
    public enum Layer: Sendable, CaseIterable {
        case dock
        case lyricPreview
        case metadata
        case header
        case backdrop
    }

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
    public let miniFrame: CGRect
    public let miniArtworkFrame: CGRect
    public let progress: CGFloat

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

    private static func isUsable(_ frame: CGRect, in bounds: CGRect) -> Bool {
        frame.width > 1 && frame.height > 1
            && bounds.insetBy(dx: -1, dy: -1).contains(frame)
            && frame.minY >= bounds.midY
    }

    public var travel: CGFloat { max(miniFrame.minY, 1) }

    public func progress(forTranslation translation: CGFloat) -> CGFloat {
        Self.clamp(translation / travel)
    }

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

    public var surfaceCornerRadius: CGFloat {
        let early = Self.easeOut(progress / 0.12)
        let floating = Self.floatingCornerRadius * early
        let capsule = miniFrame.height / 2
        let radius = Self.lerp(floating, capsule, Self.smoothstep(0.4, 1, progress))
        let surface = surfaceFrame
        return min(radius, min(surface.width, surface.height) / 2)
    }

    public var scrimOpacity: CGFloat {
        0.28 * (1 - Self.smoothstep(0, 0.85, progress))
    }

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

    public func artworkFrameInContainer(layout: CGRect, pausedScale: CGFloat = 1) -> CGRect {
        artworkFrame(layout: layout, pausedScale: pausedScale)
            .offsetBy(dx: 0, dy: surfaceFrame.minY)
    }

    public var artworkSizeFraction: CGFloat {
        1 - pow(1 - progress, 2.2)
    }

    public func artworkCornerRadius(expanded: CGFloat, compact: CGFloat) -> CGFloat {
        Self.lerp(expanded, compact, progress)
    }

    public var artworkShadowOpacity: CGFloat {
        1 - Self.smoothstep(0, 0.5, progress)
    }

    public func opacity(of layer: Layer) -> CGFloat {
        switch layer {
        case .dock: return 1 - Self.smoothstep(0, 0.26, progress)
        case .lyricPreview: return 1 - Self.smoothstep(0.04, 0.32, progress)
        case .metadata: return 1 - Self.smoothstep(0.1, 0.42, progress)
        case .header: return 1 - Self.smoothstep(0.22, 0.52, progress)
        case .backdrop: return 1 - pow(Self.clamp((progress - 0.2) / 0.8), 1.6)
        }
    }

    public var lowerContentLift: CGFloat {
        container.height * 0.22 * Self.smoothstep(0, 0.5, progress)
    }

    public var glassOpacity: CGFloat {
        Self.smoothstep(0.12, 0.3, progress) * (1 - Self.smoothstep(0.9, 1, progress))
    }

    public var compactContentOpacity: CGFloat {
        Self.smoothstep(0.74, 0.97, progress)
    }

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

public enum PlayerCollapseSettle: Sendable, Equatable {
    case collapse
    case expand

    public static func resolve(progress: CGFloat, velocity: CGFloat) -> PlayerCollapseSettle {
        if velocity < -0.35 { return .expand }
        if velocity > 1.1 { return .collapse }
        return progress + velocity * 0.18 > 0.5 ? .collapse : .expand
    }

    public static func springVelocity(progress: CGFloat, target: CGFloat, velocity: CGFloat) -> CGFloat {
        let delta = target - progress
        guard abs(delta) > 0.001 else { return 0 }
        return min(max(velocity / delta, -4), 16)
    }
}
