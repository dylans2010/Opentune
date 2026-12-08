// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import SwiftUI

nonisolated struct IconTileFrame: Identifiable, Sendable {
    let id: Int
    let symbol: String
    let center: CGPoint
    let angle: Double
    let size: CGSize
    let cornerRadius: CGFloat
    let symbolSize: CGFloat
    let symbolOpacity: Double
}

nonisolated struct IconFrame: Sendable {
    var tiles: [IconTileFrame] = []
    var platformCenter: CGPoint = .zero
    var platformWidth: CGFloat = 0
    var iconCenter: CGPoint = .zero
    var iconSide: CGFloat = 0
    var iconSymbolOpacity: Double = 0
    var iconSymbolScale: CGFloat = 1
    var iconRoundness: Double = 1
    var sheen: Double?
    var badgeCenter: CGPoint = .zero
    var badgeDiameter: CGFloat = 0
    var badgeSymbolOpacity: Double = 0

    static func iconCornerRadius(_ side: CGFloat) -> CGFloat {
        side * 0.2237
    }

    var iconCorner: CGFloat {
        min(Ease.lerp(iconSide / 2, Self.iconCornerRadius(iconSide), iconRoundness), iconSide / 2)
    }
}

nonisolated struct IconReveal: Sendable {
    static let platformDuration = 0.5
    static let gatherStart = 0.15
    static let gatherStagger = 0.08
    static let gatherDuration = 1.0
    static let meltStart = 0.9
    static let meltDuration = 0.5
    static let iconStart = 0.75
    static let iconSymbolStart = 1.4
    static let sheenStart = 1.75
    static let sheenDuration = 0.7
    static let badgeStart = 2.15
    static let textStart = 1.6
    static let end = 3.2

    private let center: CGPoint
    private let iconSide: CGFloat
    private let start: PhysicsFrame
    private let seedDiameter: CGFloat?

    init(canvasSize: CGSize, start: PhysicsFrame, center: CGPoint) {
        self.start = start
        self.center = center
        iconSide = Self.iconSide(for: canvasSize)
        seedDiameter = nil
    }

    init(canvasSize: CGSize, seed: GlassSeed) {
        start = PhysicsFrame()
        center = seed.center
        iconSide = Self.iconSide(for: canvasSize)
        seedDiameter = seed.diameter
    }

    private var lead: Double {
        seedDiameter == nil ? 0 : Self.iconStart
    }

    var settleTime: Double {
        Self.end - lead
    }

    var textTime: Double {
        Self.textStart - lead
    }

    private static func iconSide(for canvasSize: CGSize) -> CGFloat {
        canvasSize.width < 640 ? 112 : 132
    }

    func frame(at elapsed: Double) -> IconFrame {
        let time = elapsed + lead
        var frame = IconFrame()

        let closing = Ease.smoother(time / Self.platformDuration)
        frame.platformCenter = start.platformCenter
        frame.platformWidth = start.platformWidth * CGFloat(1 - closing)

        let melt = Ease.smoother((time - Self.meltStart) / Self.meltDuration)
        for (index, node) in start.nodes.enumerated() {
            let gather = Ease.smoother(
                (time - Self.gatherStart - Double(index) * Self.gatherStagger) / Self.gatherDuration
            )
            let scale = (1 - 0.4 * gather) * (1 - melt)
            guard scale > 0.01 else {
                continue
            }
            let level = (node.angle / (2 * .pi)).rounded() * 2 * .pi
            frame.tiles.append(IconTileFrame(
                id: index,
                symbol: node.symbol,
                center: Ease.lerp(node.center, center, gather),
                angle: Ease.lerp(node.angle, level, gather),
                size: CGSize(width: node.size.width * scale, height: node.size.height * scale),
                cornerRadius: node.cornerRadius * scale,
                symbolSize: node.symbolSize * scale,
                symbolOpacity: 1 - Ease.smoother(gather / 0.5)
            ))
        }

        frame.iconCenter = center
        let swell = CGFloat(Ease.spring(time - Self.iconStart, period: 1.0, damping: 0.78))
        let from = seedDiameter ?? 0
        frame.iconSide = from + (iconSide - from) * swell
        if seedDiameter != nil {
            frame.iconRoundness = Ease.smoother((time - Self.iconStart) / 0.7)
        }
        let symbol = Ease.smoother((time - Self.iconSymbolStart) / 0.5)
        frame.iconSymbolOpacity = symbol
        frame.iconSymbolScale = 0.75 + 0.25 * CGFloat(symbol)

        let sheen = (time - Self.sheenStart) / Self.sheenDuration
        if sheen > 0, sheen < 1 {
            frame.sheen = Ease.smoother(sheen)
        }

        let badgeTime = time - Self.badgeStart
        if badgeTime > 0 {
            let growth = CGFloat(Ease.spring(badgeTime, period: 0.9, damping: 0.75))
            let final = iconSide * 0.34
            let bead = GraphReveal.beadDiameter * CGFloat(Ease.smoother(badgeTime / 0.12))
            frame.badgeDiameter = bead + (final - bead) * growth
            let corner = iconSide * 0.32
            let reach = corner + iconSide * 0.08 * growth
            frame.badgeCenter = CGPoint(x: center.x + reach, y: center.y - reach)
            frame.badgeSymbolOpacity = Ease.smoother((badgeTime - 0.3) / 0.4)
        }
        return frame
    }
}
