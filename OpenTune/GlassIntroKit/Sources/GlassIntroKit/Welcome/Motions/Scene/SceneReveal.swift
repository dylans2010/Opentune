// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import SwiftUI

nonisolated struct SceneRevealFrame: Sendable {
    var lensDiameter: CGFloat?
    var level: Float
    var sweep: Float

    var isSweeping: Bool {
        sweep < 1.5
    }
}

nonisolated struct SceneReveal: Sendable {
    static let gatherSpeed = 2.4
    static let orbStart = (SymbolScatter.gatherFrom - SymbolScatter.emergeStart) / gatherSpeed
    static let centerOutDuration = 0.5
    static let expandStart = orbStart + 1.16
    static let expandDuration = 0.9
    static let glassFadeStart = orbStart + 1.71
    static let orbEnd = orbStart + 2.16
    static let glassFadeDuration = 0.4
    static let glassReturnDelay = 0.05
    static let seedSceneFade = 0.3
    static let gatherEase = 0.4
    static let sweepStart = orbStart + 2.46
    static let sweepInterval = 1.6
    static let sweepDuration = 1.1
    static let sweepCount = 2
    static let firstLevel = 1
    static let textStart = sweepStart
    static let end = sweepStart + Double(sweepCount) * sweepInterval
    static let finalLevel = firstLevel + sweepCount
    static let litTextStart = glassFadeStart
    static let litEnd = sweepStart

    private static let expandCurve = UnitCurve.bezier(
        startControlPoint: UnitPoint(x: 0.55, y: 0),
        endControlPoint: UnitPoint(x: 0.25, y: 1)
    )

    private static let sweepCurve = UnitCurve.bezier(
        startControlPoint: UnitPoint(x: 0.45, y: 0),
        endControlPoint: UnitPoint(x: 0.4, y: 1)
    )

    let center: CGPoint
    let centerFraction: CGPoint
    let lensSize: CGFloat
    let coverSize: CGFloat
    let revealsRendering: Bool

    init(canvasSize: CGSize, center: CGPoint, revealsRendering: Bool = true) {
        self.center = center
        self.revealsRendering = revealsRendering
        centerFraction = CGPoint(
            x: center.x / max(canvasSize.width, 1),
            y: center.y / max(canvasSize.height, 1)
        )
        lensSize = min(canvasSize.width, canvasSize.height) * (canvasSize.width < 640 ? 0.58 : 0.42)
        let reach = max(
            hypot(center.x, center.y),
            hypot(canvasSize.width - center.x, center.y),
            hypot(center.x, canvasSize.height - center.y),
            hypot(canvasSize.width - center.x, canvasSize.height - center.y)
        )
        coverSize = reach * 2 + 80
    }

    var sweepTotal: Int {
        revealsRendering ? Self.sweepCount : 0
    }

    var openingLevel: Int {
        Self.finalLevel - sweepTotal
    }

    var textStart: Double {
        revealsRendering ? Self.textStart : Self.litTextStart
    }

    var end: Double {
        revealsRendering ? Self.end : Self.litEnd
    }

    func nativeTime(at time: Double) -> Double {
        let played = max(SymbolScatter.gatherFrom - time * Self.gatherSpeed, SymbolScatter.emergeStart)
        let rest = SymbolScatter.end - SymbolScatter.gatherFrom
        return played + rest * (1 - Ease.smoother(time / Self.gatherEase))
    }

    func glassOpacity(at time: Double) -> Double {
        guard time >= Self.glassFadeStart, time < Self.orbEnd + Self.glassReturnDelay else {
            return 1
        }
        return 1 - UnitCurve.easeOut.value(at: min((time - Self.glassFadeStart) / Self.glassFadeDuration, 1))
    }

    func centerRemaining(at time: Double) -> CGFloat {
        let t = min(max((time - Self.orbStart) / Self.centerOutDuration, 0), 1)
        return 1 - t * t * (3 - 2 * t)
    }

    func orbDiameter(at time: Double) -> CGFloat {
        orbDiameter(at: time, from: 0)
    }

    func orbDiameter(at time: Double, from start: CGFloat) -> CGFloat {
        guard time >= Self.orbStart, time < Self.orbEnd else {
            return 0
        }
        let grown = start + (lensSize - start) * CGFloat(Ease.spring(time - Self.orbStart, period: 0.8, damping: 0.72))
        guard time > Self.expandStart else {
            return grown
        }
        let t = Self.expandCurve.value(at: min((time - Self.expandStart) / Self.expandDuration, 1))
        return grown + (coverSize - grown) * t
    }

    func scene(at time: Double, orbFrom: CGFloat = 0) -> SceneRevealFrame {
        let orb = orbDiameter(at: time, from: orbFrom)
        let opened = time > Self.expandStart
            ? Self.expandCurve.value(at: min((time - Self.expandStart) / Self.expandDuration, 1))
            : 0
        let lens: CGFloat? = time >= Self.orbEnd ? coverSize : orb * (0.97 + 0.03 * CGFloat(opened))
        for index in 0..<sweepTotal {
            let start = Self.sweepStart + Double(index) * Self.sweepInterval
            if time < start {
                return SceneRevealFrame(lensDiameter: lens, level: Float(openingLevel + index), sweep: 2)
            }
            if time < start + Self.sweepDuration {
                let fraction = Self.sweepCurve.value(at: (time - start) / Self.sweepDuration)
                return SceneRevealFrame(
                    lensDiameter: lens,
                    level: Float(openingLevel + index + 1),
                    sweep: Float(-0.02 + fraction * 1.04)
                )
            }
        }
        return SceneRevealFrame(lensDiameter: lens, level: Float(Self.finalLevel), sweep: 2)
    }
}
