// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import SwiftUI

nonisolated struct GlassFrame {
    var from: Double = 0
    var through: Double = 0
    var travel: CGSize = .zero
    var markCenter: CGPoint?
    var markGrowth: Double = 0
    var apertureOpening: Double = 0
    var morph: Double = 0
    var centerScale: CGFloat = 1
    var orbDiameter: CGFloat = 0
    var orbCenter: CGPoint?
    var wires: [Path] = []
    var beads: [CGPoint] = []
    var beadDiameters: [CGFloat] = []
    var nodes: [(rect: CGRect, cornerRadius: CGFloat)] = []

    static func written(through progress: Double) -> GlassFrame {
        GlassFrame(through: progress)
    }
}

nonisolated extension GlassFrame {
    func path(layout: HelloLayout, markDimension: CGFloat, context: IntroContext) -> Path {
        let frame = self
        let markOutline = context.markOutline
        let markSymbolOutline = context.markSymbolOutline
        let centerGlyph = context.centerGlyph
        var path = Path()
        if frame.through > frame.from {
            path = layout.centerline(from: frame.from, through: frame.through)
                .strokedPath(StrokeStyle(
                    lineWidth: layout.lineWidth(at: frame.through),
                    lineCap: .round,
                    lineJoin: .round
                ))
                .applying(CGAffineTransform(translationX: frame.travel.width, y: frame.travel.height))
        }
        if let center = frame.markCenter {
            let full = markDimension * markOutline.bodyDiameterRatio
            let point = layout.lineWidth(at: 1)
            let diameter = point + (full - point) * frame.markGrowth
            let scale = max(diameter / full, 0.001)
            let side = markDimension
            let morph = centerGlyph == nil ? 0 : frame.morph
            let shrink = Ease.smoother(morph / 0.75)
            let grow = Ease.smoother((morph - 0.2) / 0.8)
            var outline = Path()
            if morph < 1 {
                let markScale = centerGlyph == nil
                    ? scale * frame.centerScale
                    : scale * (1 - 0.6 * shrink)
                outline = markOutline
                    .path(
                        in: CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side),
                        apertureOpening: frame.apertureOpening * (1 - shrink),
                        symbolOutline: markSymbolOutline
                    )
                    .applying(
                        CGAffineTransform(translationX: center.x, y: center.y)
                            .scaledBy(x: markScale, y: markScale)
                            .translatedBy(x: -center.x, y: -center.y)
                    )
            }
            if morph > 0.2, let centerGlyph {
                let glyph = centerGlyph.path(
                    centeredAt: center,
                    side: full * 0.92 * frame.centerScale * (0.35 + 0.65 * grow)
                )
                outline = outline.isEmpty ? glyph : outline.union(glyph)
            }
            path = path.isEmpty ? outline : path.union(outline)
        }
        if frame.orbDiameter > 0.5, let center = frame.markCenter ?? frame.orbCenter {
            let radius = frame.orbDiameter / 2
            let orb = Path(ellipseIn: CGRect(
                x: center.x - radius,
                y: center.y - radius,
                width: frame.orbDiameter,
                height: frame.orbDiameter
            ))
            path = path.isEmpty ? orb : path.union(orb)
        }
        for wire in frame.wires {
            let stroke = wire.strokedPath(StrokeStyle(lineWidth: GraphReveal.wireWidth, lineCap: .round))
            path = path.isEmpty ? stroke : path.union(stroke)
        }
        for (index, bead) in frame.beads.enumerated() {
            let diameter = index < frame.beadDiameters.count ? frame.beadDiameters[index] : GraphReveal.beadDiameter
            guard diameter > 0.1 else {
                continue
            }
            let radius = diameter / 2
            let dot = Path(ellipseIn: CGRect(
                x: bead.x - radius,
                y: bead.y - radius,
                width: diameter,
                height: diameter
            ))
            path = path.isEmpty ? dot : path.union(dot)
        }
        for node in frame.nodes {
            let tile = Path(roundedRect: node.rect, cornerRadius: node.cornerRadius, style: .continuous)
            path = path.isEmpty ? tile : path.union(tile)
        }
        return path.normalized(eoFill: false)
    }

}
