// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import SwiftUI

nonisolated struct SymbolsMotion: PageMotion {
    static let seedLead = 0.8

    let context: IntroContext
    private let scatter: SymbolScatter
    private let layout: HelloLayout
    private let lead: Double

    static func continues(from handoff: IntroHandoff) -> Bool {
        if case .mark = handoff {
            return true
        }
        return false
    }

    init(entry: IntroEntry, context: IntroContext) {
        self.context = context
        let canvas = context.canvas
        scatter = SymbolScatter(canvasSize: canvas.size, center: canvas.graphicCenter, symbols: context.symbols)
        layout = .resting(in: canvas)
        if case .handoff(.mark) = entry {
            lead = 0
        } else {
            lead = Self.seedLead
        }
    }

    var settleTime: Double {
        lead + SymbolScatter.end
    }

    var textTime: Double {
        lead + SymbolScatter.textStart
    }

    var absorbsSeed: Bool {
        true
    }

    func frame(at time: Double, interaction: IntroInteraction) -> IntroFrame {
        let canvas = context.canvas
        let scatterTime = max(time - lead, 0)

        var glass = GlassFrame()
        glass.markCenter = canvas.graphicCenter
        glass.markGrowth = markGrowth(at: time)
        glass.apertureOpening = apertureOpening(at: time)
        glass.morph = scatter.morph(at: scatterTime)
        glass.centerScale = scatter.centerScale(at: scatterTime)
        if context.centerGlyph != nil {
            glass.centerScale *= scatter.glyphEmergence(at: scatterTime)
            glass.markGrowth *= scatter.bodyRemaining(at: scatterTime)
        }

        var frame = IntroFrame()
        frame.glass = [GlassPiece(
            id: "main",
            path: glass.path(layout: layout, markDimension: canvas.markDimension, context: context)
        )]
        for bubble in scatter.bubbles(at: scatterTime) {
            frame.glass.append(bubble.glassPiece(outline: context.outlines[bubble.symbol]))
        }
        return frame
    }

    func handoff(at time: Double, interaction: IntroInteraction) -> IntroHandoff {
        .symbols(scatter: context.symbols, center: context.centerSymbol)
    }

    private func markGrowth(at time: Double) -> Double {
        guard lead > 0 else {
            return 1
        }
        let full = context.canvas.markDimension * context.markOutline.bodyDiameterRatio
        let point = layout.lineWidth(at: 1)
        let seed = Ease.clamp((context.canvas.seed.diameter - point) / max(full - point, 1))
        return Ease.lerp(seed, 1, Ease.smoother(time / lead))
    }

    private func apertureOpening(at time: Double) -> Double {
        guard lead > 0 else {
            return 1
        }
        return Ease.smoother((time - lead * 0.25) / (lead * 0.75))
    }
}
