// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import SwiftUI

nonisolated struct PhysicsGrowthNode: Identifiable, Sendable {
    let id: Int
    let symbol: String
    let rect: CGRect
    let cornerRadius: CGFloat
    let symbolSize: CGFloat
    let symbolOpacity: Double
    let symbolScale: CGFloat
    var isVisible: Bool {
        rect.width > 0.5 && rect.height > 0.5
    }
}

nonisolated struct PhysicsGrowth: Sendable {
    static let duration = 0.75
    static let stagger = 0.05
    private static let seedFadeStart = 0.04
    private static let seedFadeDuration = 0.55

    let seed: GlassSeed
    private let resting: [GraphNodeFrame]

    init(seed: GlassSeed, resting: [GraphNodeFrame]) {
        self.seed = seed
        self.resting = resting
    }

    func seedScale(at time: Double) -> CGFloat {
        CGFloat(1 - Ease.smoother((time - Self.seedFadeStart) / Self.seedFadeDuration))
    }

    func nodes(at time: Double) -> [PhysicsGrowthNode] {
        let span = Self.duration - Self.stagger * Double(max(resting.count - 1, 0))
        return resting.enumerated().map { index, node in
            let progress = (time - Self.stagger * Double(index)) / span
            let travel = Ease.easeOut(progress)
            let swell = Ease.smoother(progress)
            let target = CGPoint(x: node.rect.midX, y: node.rect.midY)
            let center = Ease.lerp(seed.center, target, travel)
            let size = CGSize(width: node.rect.width * swell, height: node.rect.height * swell)
            let radius = min(node.cornerRadius * swell, min(size.width, size.height) / 2)
            let label = Ease.smoother((progress - 0.45) / 0.5)
            return PhysicsGrowthNode(
                id: node.id,
                symbol: node.symbol,
                rect: CGRect(
                    x: center.x - size.width / 2,
                    y: center.y - size.height / 2,
                    width: size.width,
                    height: size.height
                ),
                cornerRadius: radius,
                symbolSize: node.symbolSize,
                symbolOpacity: label,
                symbolScale: 0.7 + 0.3 * CGFloat(label)
            )
        }
    }
}
