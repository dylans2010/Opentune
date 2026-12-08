// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import SwiftUI

nonisolated protocol IntroMotion: Sendable {
    var context: IntroContext { get }
    var settleTime: Double { get }
    var textTime: Double { get }
    var isLive: Bool { get }
    var isInteractive: Bool { get }
    var absorbsSeed: Bool { get }
    var exitDuration: Double { get }

    func frame(at time: Double, interaction: IntroInteraction) -> IntroFrame
    func handoff(at time: Double, interaction: IntroInteraction) -> IntroHandoff
    func exitFrame(from frame: IntroFrame, at time: Double, progress: Double) -> IntroFrame
}

nonisolated extension IntroMotion {
    var isLive: Bool {
        false
    }

    var isInteractive: Bool {
        false
    }

    var absorbsSeed: Bool {
        false
    }

    var exitDuration: Double {
        IntroFrame.collapseDuration
    }

    func handoff(at time: Double, interaction: IntroInteraction) -> IntroHandoff {
        .other
    }

    func exitFrame(from frame: IntroFrame, at time: Double, progress: Double) -> IntroFrame {
        frame.collapsed(into: context.canvas.seed, progress: progress, canvas: context.canvas)
    }
}

nonisolated enum IntroEntry: Sendable {
    case seed
    case empty
    case handoff(IntroHandoff)
}

nonisolated enum IntroHandoff: Sendable {
    case launch
    case word
    case mark
    case symbols(scatter: [String], center: String?)
    case scene(yaw: Float, pitch: Float = 0, lift: Float = 0, look: SceneLook = .standard)
    case graph(GraphFrame)
    case fallen(PhysicsFrame)
    case other
}

nonisolated struct IntroInteraction: Sendable {
    var yawOffset: Double = 0
    var reducesMotion = false
}

nonisolated struct IntroContext: Sendable {
    let canvas: IntroCanvas
    let markOutline: GlassIntroMarkOutline
    let outlines: [String: Path]
    let page: Int
    let symbols: [String]
    let centerSymbol: String?
    var graph: GlassIntroGraph? = nil
    var scene = SceneLook.standard
    let markSymbol: String?
    let words: [String]
    let textTop: CGFloat

    var nodeGraph: GlassIntroGraph {
        graph ?? .branching(symbols.isEmpty ? GlassIntroPage.defaultNodeSymbols : symbols)
    }

    var markSymbolOutline: Path? {
        markSymbol.flatMap { outlines[$0] }
    }

    var centerGlyph: CenterGlyph? {
        centerSymbol.flatMap { outlines[$0] }.map(CenterGlyph.init(unitPath:))
    }

    func glassMark(in rect: CGRect, opening: CGFloat) -> Path {
        markOutline.path(in: rect, apertureOpening: opening, symbolOutline: markSymbolOutline)
    }
}
