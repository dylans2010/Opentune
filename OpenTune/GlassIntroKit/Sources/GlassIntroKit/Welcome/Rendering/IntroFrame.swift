// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import SwiftUI

nonisolated struct IntroFrame: Sendable {
    var glass: [GlassPiece] = []
    var looseGlass: [GlassPiece] = []
    var glassOpacity: Double = 1
    var symbols: [SymbolSprite] = []
    var lines: [LineSprite] = []
    var particles: [ParticleSprite] = []
    var sheens: [SheenSprite] = []
    var scene: SceneSprite?
    var mark: MarkSprite?
    var card: CardSprite?

    static func seed(_ seed: GlassSeed) -> IntroFrame {
        IntroFrame(glass: [seed.piece()])
    }
}

nonisolated struct GlassPiece: Identifiable, Sendable {
    let id: String
    var path: Path
    var blur: CGFloat = 0
    var opacity: Double = 1
    var tint: Double = 0
}

nonisolated struct SymbolSprite: Identifiable, Sendable {
    let id: String
    var name: String
    var center: CGPoint
    var size: CGFloat
    var weight: Font.Weight = .medium
    var angle: Double = 0
    var scale: CGFloat = 1
    var opacity: Double = 1
}

nonisolated struct LineSprite: Identifiable, Sendable {
    let id: String
    var center: CGPoint
    var width: CGFloat
    var thickness: CGFloat = 1.5
    var opacity: Double = 0.55
}

nonisolated struct ParticleSprite: Sendable {
    var center: CGPoint
    var diameter: CGFloat
    var opacity: Double
}

nonisolated struct SheenSprite: Identifiable, Sendable {
    let id: String
    var rect: CGRect
    var cornerRadius: CGFloat
    var progress: Double
}

nonisolated struct SceneSprite: Sendable {
    var lensDiameter: CGFloat?
    var lensCenter: CGPoint
    var cubeCenter: CGPoint
    var level: Float
    var sweep: Float
    var yaw: Float
    var opacity: Double = 1
    var pitch: Float = 0
    var lift: Float = 0
    var look = SceneLook.standard

    var pose: ScenePose {
        get { ScenePose(yaw: yaw, pitch: pitch, lift: lift) }
        set {
            yaw = newValue.yaw
            pitch = newValue.pitch
            lift = newValue.lift
        }
    }
}

nonisolated struct MarkSprite: Sendable {
    var center: CGPoint
    var scale: CGFloat
    var detail: Double
    var opacity: Double
    var colour: Double?
    var glow: Double = 0
    var swell: CGFloat = 1
}

nonisolated struct CardSprite: Sendable {
    var page: Int
    var rect: CGRect
    var contentOpacity: Double
    var contentScale: CGFloat
}
