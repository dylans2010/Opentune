// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import SwiftUI

nonisolated struct CardMotion: PageMotion {
    static let glassID = "card"
    static let springPeriod = 0.8
    static let springDamping = 0.85

    let context: IntroContext
    private let layout: CardLayout

    static func continues(from handoff: IntroHandoff) -> Bool {
        false
    }

    init(entry: IntroEntry, context: IntroContext) {
        self.context = context
        layout = CardLayout(canvas: context.canvas, textTop: context.textTop)
    }

    var settleTime: Double {
        1.2
    }

    var textTime: Double {
        0.6
    }

    var absorbsSeed: Bool {
        true
    }

    func frame(at time: Double, interaction: IntroInteraction) -> IntroFrame {
        let seed = context.canvas.seed
        let spread = Ease.spring(time, period: Self.springPeriod, damping: Self.springDamping)
        let rect = layout.rect(from: seed, progress: spread)
        let radius = layout.cornerRadius(of: rect, from: seed, progress: spread)

        let piece = GlassPiece(
            id: Self.glassID,
            path: Path(roundedRect: rect, cornerRadius: radius, style: .circular)
        )
        let shown = Ease.smoother((time - 0.45) / 0.5)
        let card = CardSprite(
            page: context.page,
            rect: rect,
            contentOpacity: shown,
            contentScale: Ease.lerp(0.96, 1, shown)
        )
        return IntroFrame(glass: [piece], card: card)
    }
}
