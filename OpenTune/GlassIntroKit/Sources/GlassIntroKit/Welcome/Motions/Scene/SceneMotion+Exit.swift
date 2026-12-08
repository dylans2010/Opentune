// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import SwiftUI

nonisolated extension SceneMotion {
    static let sweepFadeShare = 0.2
    static let fadingLensShare: CGFloat = 0.08

    func exitFrame(from frame: IntroFrame, at time: Double, progress: Double) -> IntroFrame {
        let canvas = context.canvas
        var rest = frame
        let sweep = rest.glass.first { $0.id == "sweep" }
        rest.glass.removeAll { $0.id == "sweep" }
        var result = rest.collapsed(into: canvas.seed, progress: progress, canvas: canvas)
        if var sweep {
            let remaining = 1 - Ease.smoother(progress / Self.sweepFadeShare)
            if remaining > 0.001 {
                sweep.opacity *= remaining
                result.glass.append(sweep)
            }
        }
        if var scene = result.scene, let lens = scene.lensDiameter {
            let end = canvas.seed.diameter * 0.97
            let area = canvas.size.width * canvas.size.height * Self.fadingLensShare
            let start = max((area * 4 / .pi).squareRoot(), end + 1)
            scene.opacity = (frame.scene?.opacity ?? 1) * Ease.smoother(Double((lens - end) / (start - end)))
            result.scene = scene
        }
        return result
    }
}
