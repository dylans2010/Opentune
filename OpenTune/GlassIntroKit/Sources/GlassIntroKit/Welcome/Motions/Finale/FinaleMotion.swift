// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import SwiftUI

nonisolated struct FinaleMotion: PageMotion {
    let context: IntroContext
    let reveal: FinaleReveal
    private static let colourFadeIn = 0.2
    static let wordTint = 0.12

    static func continues(from handoff: IntroHandoff) -> Bool {
        true
    }

    init(entry: IntroEntry, context: IntroContext) {
        self.context = context
        reveal = FinaleReveal(canvasSize: context.canvas.size, lines: context.words)
    }

    var settleTime: Double {
        reveal.end
    }

    var textTime: Double {
        0
    }

    var blackTime: Double {
        reveal.blackStart
    }

    func frame(at time: Double, interaction: IntroInteraction) -> IntroFrame {
        let canvas = context.canvas
        let finale = reveal.frame(at: time)
        var frame = IntroFrame()
        frame.looseGlass = finale.words.map {
            GlassPiece(id: "word.\($0.id)", path: $0.path, blur: $0.blur, opacity: $0.opacity, tint: Self.wordTint)
        }
        if finale.glassMarkGrowth > 0 {
            let outline = GlassFrame(
                markCenter: canvas.center,
                markGrowth: finale.glassMarkGrowth,
                apertureOpening: 1
            ).path(layout: HelloLayout.resting(in: canvas), markDimension: canvas.markDimension, context: context)
            frame.glass = [GlassPiece(id: "main", path: outline)]
        }
        frame.glassOpacity = finale.glassMarkOpacity
        if finale.colour > 0 {
            frame.mark = MarkSprite(
                center: canvas.center,
                scale: 1,
                detail: 1,
                opacity: Ease.smoother(finale.colour / Self.colourFadeIn),
                colour: finale.colour,
                glow: finale.glow,
                swell: finale.swell
            )
        }
        return frame
    }

    func handoff(at time: Double, interaction: IntroInteraction) -> IntroHandoff {
        .launch
    }
}
