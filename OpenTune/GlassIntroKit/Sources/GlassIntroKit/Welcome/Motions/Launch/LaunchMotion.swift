// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import SwiftUI

nonisolated struct LaunchMotion: PageMotion {
    let context: IntroContext

    static let leaveDuration = 1.6
    static let restShare = 0.35
    static let glassShare = 0.6

    static func continues(from handoff: IntroHandoff) -> Bool {
        false
    }

    init(entry: IntroEntry, context: IntroContext) {
        self.context = context
    }

    var settleTime: Double {
        0
    }

    var textTime: Double {
        0
    }

    var absorbsSeed: Bool {
        true
    }

    var exitDuration: Double {
        Self.leaveDuration
    }

    func frame(at time: Double, interaction: IntroInteraction) -> IntroFrame {
        IntroFrame(mark: MarkSprite(center: context.canvas.center, scale: 1, detail: 1, opacity: 1))
    }

    func handoff(at time: Double, interaction: IntroInteraction) -> IntroHandoff {
        .launch
    }

    func exitFrame(from frame: IntroFrame, at time: Double, progress: Double) -> IntroFrame {
        let canvas = context.canvas
        let p = Ease.clamp(progress)
        guard p < 1 else {
            return .seed(canvas.seed)
        }
        let leaving = Ease.clamp((p - Self.restShare) / (1 - Self.restShare))
        let travel = Ease.smoother(leaving)
        let detail = 1 - Ease.smoother(leaving / 0.6)
        let glass = Ease.smoother((p - Self.glassShare) / 0.3)
        let body = 1 - Ease.smoother((p - (Self.glassShare + 0.1)) / 0.3)

        var result = IntroFrame()
        if glass > 0 {
            var seed = canvas.seed.piece()
            seed.opacity = glass
            result.glass = [seed]
        }
        if body > 0 {
            result.mark = MarkSprite(
                center: Ease.lerp(canvas.center, canvas.seed.center, travel),
                scale: canvas.seed.diameter / max(canvas.bodyDiameter, 1),
                detail: detail,
                opacity: body
            )
        }
        return result
    }
}
