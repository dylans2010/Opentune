// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import SwiftUI

nonisolated struct GraphMotion: PageMotion {
    let context: IntroContext
    let reveal: GraphReveal
    let heldPose: ScenePose?
    let heldLook: SceneLook
    let cubeCenter: CGPoint

    static func continues(from handoff: IntroHandoff) -> Bool {
        if case .scene = handoff {
            return true
        }
        return false
    }

    init(entry: IntroEntry, context: IntroContext) {
        self.context = context
        let canvas = context.canvas
        let scene = SceneReveal(canvasSize: canvas.size, center: canvas.graphicCenter)
        cubeCenter = scene.centerFraction
        if case .handoff(.scene(let yaw, let pitch, let lift, let look)) = entry {
            heldPose = ScenePose(yaw: yaw, pitch: pitch, lift: lift)
            heldLook = look
            reveal = GraphReveal(canvasSize: canvas.size, reveal: scene, graph: context.nodeGraph)
        } else {
            heldPose = nil
            heldLook = .standard
            reveal = GraphReveal(
                canvasSize: canvas.size,
                reveal: scene,
                graph: context.nodeGraph,
                seedDiameter: canvas.seed.diameter
            )
        }
    }

    var settleTime: Double {
        reveal.settleTime
    }

    var textTime: Double {
        reveal.textTime
    }

    var absorbsSeed: Bool {
        true
    }

    func handoff(at time: Double, interaction: IntroInteraction) -> IntroHandoff {
        .graph(reveal.frame(at: max(time, settleTime)))
    }
}
