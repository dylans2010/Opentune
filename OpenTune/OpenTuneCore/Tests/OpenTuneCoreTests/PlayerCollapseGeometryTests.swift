import Foundation
import Testing
@testable import OpenTuneCore

private let container = CGSize(width: 402, height: 874)
private let mini = CGRect(x: 28, y: 738, width: 346, height: 52)
private let miniArtwork = CGRect(x: 38, y: 747, width: 34, height: 34)
private let expandedArtwork = CGRect(x: 22, y: 122, width: 358, height: 358)
private let fallback = PlayerCollapseGeometry.CompactMetrics(
    stripHeight: 52, artworkSide: 34, artworkLeadingInset: 10, horizontalMargin: 20, bottomClearance: 90
)

private func geometry(_ progress: CGFloat, mini: CGRect = mini, artwork: CGRect = miniArtwork) -> PlayerCollapseGeometry {
    PlayerCollapseGeometry(
        container: container,
        measuredMiniFrame: mini,
        measuredMiniArtworkFrame: artwork,
        fallback: fallback,
        progress: progress
    )
}

private let steps: [CGFloat] = stride(from: 0, through: 1, by: 0.01).map { CGFloat($0) }

@Test func collapseEndpointsMatchFullScreenAndMiniPlayer() {
    let expanded = geometry(0)
    #expect(expanded.surfaceFrame == CGRect(origin: .zero, size: container))
    #expect(expanded.surfaceCornerRadius == 0)
    #expect(expanded.artworkFrame(layout: expandedArtwork) == expandedArtwork)
    #expect(expanded.compactContentOpacity == 0)
    #expect(expanded.glassOpacity == 0)
    for layer in PlayerCollapseGeometry.Layer.allCases {
        #expect(expanded.opacity(of: layer) == 1)
    }

    let collapsed = geometry(1)
    #expect(collapsed.surfaceFrame == mini)
    #expect(collapsed.surfaceCornerRadius == mini.height / 2)
    #expect(collapsed.artworkFrameInContainer(layout: expandedArtwork) == miniArtwork)
    #expect(collapsed.artworkFrameInContainer(layout: expandedArtwork, pausedScale: 0.9) == miniArtwork)
    #expect(collapsed.compactContentOpacity == 1)
    #expect(collapsed.scrimOpacity == 0)
    for layer in PlayerCollapseGeometry.Layer.allCases {
        #expect(collapsed.opacity(of: layer) == 0)
    }
}

@Test func collapseSurfaceFollowsTheFingerAndNeverGrows() {
    var previous = geometry(0).surfaceFrame
    for step in steps.dropFirst() {
        let g = geometry(step)
        let surface = g.surfaceFrame
        // The top edge is exactly the drag distance.
        #expect(abs(surface.minY - g.travel * step) < 0.001)
        #expect(g.progress(forTranslation: surface.minY) - step < 0.0001)
        #expect(surface.height <= previous.height + 0.001)
        #expect(surface.width <= previous.width + 0.001)
        #expect(surface.height >= mini.height - 0.001)
        #expect(surface.maxY >= mini.maxY - 0.001)
        #expect(surface.minX <= mini.minX + 0.001)
        #expect(g.surfaceCornerRadius <= min(surface.width, surface.height) / 2 + 0.001)
        previous = surface
    }
    // Rounded and floating early, still nearly full width.
    let early = geometry(0.12)
    #expect(early.surfaceCornerRadius >= 36)
    #expect(early.surfaceFrame.width > container.width * 0.95)
    #expect(early.surfaceFrame.maxY < container.height)
}

@Test func collapseArtworkStaysSquareInsideTheSurfaceAndMovesToLeading() {
    var previousSide = expandedArtwork.width
    var previousMidX = expandedArtwork.midX
    for step in steps {
        for paused in [CGFloat(1), 0.9] {
            let g = geometry(step)
            let frame = g.artworkFrameInContainer(layout: expandedArtwork, pausedScale: paused)
            #expect(abs(frame.width - frame.height) < 0.001)
            #expect(g.surfaceFrame.insetBy(dx: -0.5, dy: -0.5).contains(frame))
        }
        let frame = geometry(step).artworkFrameInContainer(layout: expandedArtwork)
        #expect(frame.width <= previousSide + 0.001)
        #expect(frame.midX <= previousMidX + 0.001)
        previousSide = frame.width
        previousMidX = frame.midX
    }
    // Well before the end the artwork is a small square on the leading side,
    // in the upper part of the surface.
    let middle = geometry(0.5)
    let frame = middle.artworkFrameInContainer(layout: expandedArtwork)
    #expect(frame.width < expandedArtwork.width * 0.4)
    #expect(frame.midX < container.width * 0.3)
    #expect(frame.midY < middle.surfaceFrame.midY)
    // It starts shrinking immediately.
    #expect(geometry(0.1).artworkFrame(layout: expandedArtwork).width < expandedArtwork.width * 0.85)
}

@Test func collapsePausedArtworkStartsFromItsDisplayedFrame() {
    let displayed = geometry(0).artworkFrame(layout: expandedArtwork, pausedScale: 0.9)
    #expect(abs(displayed.width - expandedArtwork.width * 0.9) < 0.001)
    #expect(abs(displayed.midX - expandedArtwork.midX) < 0.001)
    #expect(abs(displayed.midY - expandedArtwork.midY) < 0.001)
    let nudged = geometry(0.001).artworkFrame(layout: expandedArtwork, pausedScale: 0.9)
    #expect(abs(nudged.width - displayed.width) < 1)
    #expect(abs(nudged.minX - displayed.minX) < 1)
    #expect(abs(nudged.minY - displayed.minY) < 1)
}

@Test func collapseLayersLeaveInOrder() {
    for step in steps {
        let g = geometry(step)
        #expect(g.opacity(of: .dock) <= g.opacity(of: .lyricPreview) + 0.0001)
        #expect(g.opacity(of: .lyricPreview) <= g.opacity(of: .metadata) + 0.0001)
        #expect(g.opacity(of: .metadata) <= g.opacity(of: .header) + 0.0001)
    }
    // Navigation outlives the dock; everything expanded is gone before the
    // compact row appears; the wash is still mostly there at the midpoint and
    // mostly gone near the end.
    let early = geometry(0.26)
    #expect(early.opacity(of: .dock) == 0)
    #expect(early.opacity(of: .header) > 0.9)
    let late = geometry(0.74)
    #expect(late.opacity(of: .header) == 0)
    #expect(late.compactContentOpacity == 0)
    #expect(geometry(0.5).opacity(of: .backdrop) > 0.7)
    #expect(geometry(0.9).opacity(of: .backdrop) < 0.25)
    #expect(geometry(0.6).glassOpacity == 1)
}

@Test func collapseFallsBackWhenTheMiniPlayerWasNotMeasured() {
    for bad in [CGRect.zero, CGRect(x: 0, y: -400, width: 300, height: 52), CGRect(x: 10, y: 100, width: 300, height: 52)] {
        let g = geometry(1, mini: bad, artwork: .zero)
        #expect(g.miniFrame.maxY <= container.height)
        #expect(g.miniFrame.minY > container.height / 2)
        #expect(g.miniFrame.contains(g.miniArtworkFrame))
        #expect(g.surfaceFrame == g.miniFrame)
    }
}

@Test func collapseSettleHonoursDistanceAndVelocity() {
    #expect(PlayerCollapseSettle.resolve(progress: 0.1, velocity: 0) == .expand)
    #expect(PlayerCollapseSettle.resolve(progress: 0.6, velocity: 0) == .collapse)
    #expect(PlayerCollapseSettle.resolve(progress: 0.1, velocity: 1.5) == .collapse)
    #expect(PlayerCollapseSettle.resolve(progress: 0.8, velocity: -0.6) == .expand)
    #expect(PlayerCollapseSettle.resolve(progress: 0.35, velocity: 0.9) == .collapse)
    #expect(PlayerCollapseSettle.springVelocity(progress: 0.5, target: 1, velocity: 1) == 2)
    #expect(PlayerCollapseSettle.springVelocity(progress: 0.5, target: 0, velocity: -1) == 2)
    #expect(PlayerCollapseSettle.springVelocity(progress: 1, target: 1, velocity: 3) == 0)
    #expect(PlayerCollapseSettle.springVelocity(progress: 0.99, target: 1, velocity: 9) == 16)
}
