// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import SwiftUI

nonisolated struct GreetingPlan: Sendable {
    enum Start: Sendable {
        case launch
        case seed
    }

    static let launchRest = 1.5
    static let seedRest = 0.15
    static let shrinkDuration = 0.95
    static let approachDelay = 0.35
    static let approachDuration = 0.8
    static let writingDuration = 3.2
    static let tipFadeDuration = 0.5
    static let textShare = 0.72

    struct Pen: Sendable {
        var center: CGPoint
        var diameter: CGFloat
        var detail: Double
        var progress: Double
        var opacity: Double
    }

    let canvas: IntroCanvas
    let layout: HelloLayout
    let origin: CGPoint
    let shrinkStart: Double
    private let approach: (CGPoint, CGPoint, CGPoint, CGPoint)
    private let writingCurve: UnitCurve

    private static let approachCurve = UnitCurve.bezier(
        startControlPoint: UnitPoint(x: 0.45, y: 0),
        endControlPoint: UnitPoint(x: 0.65, y: 0.65)
    )

    private static let shrinkCurve = UnitCurve.bezier(
        startControlPoint: UnitPoint(x: 0.45, y: 0),
        endControlPoint: UnitPoint(x: 0.2, y: 1)
    )

    init(canvas: IntroCanvas, start: Start) {
        self.canvas = canvas
        layout = HelloLayout.resting(in: canvas)
        switch start {
        case .launch:
            origin = canvas.center
            shrinkStart = Self.launchRest
        case .seed:
            origin = canvas.seed.center
            shrinkStart = Self.seedRest
        }

        let step = 0.002
        let first = layout.penPoint(at: 0)
        let ahead = layout.penPoint(at: step)
        let travel = max(hypot(ahead.x - first.x, ahead.y - first.y), 0.0001)
        let heading = CGPoint(x: (ahead.x - first.x) / travel, y: (ahead.y - first.y) / travel)

        let distance = hypot(first.x - origin.x, first.y - origin.y)
        let lead = max(distance * 0.5, 24)
        let p1 = CGPoint(
            x: origin.x + (first.x - origin.x) * 0.25,
            y: origin.y + (first.y - origin.y) * 0.25
        )
        let p2 = CGPoint(x: first.x - heading.x * lead, y: first.y - heading.y * lead)
        approach = (origin, p1, p2, first)

        let arrivalSpeed = 3 * lead / Self.approachDuration
        let penSpeed = travel / step / Self.writingDuration
        let initialSlope = min(max(arrivalSpeed / penSpeed, 0.05), 2)
        writingCurve = UnitCurve.bezier(
            startControlPoint: UnitPoint(x: 0.2, y: 0.2 * initialSlope),
            endControlPoint: UnitPoint(x: 0.4, y: 1)
        )
    }

    var approachStart: Double {
        shrinkStart + Self.approachDelay
    }

    var writingStart: Double {
        approachStart + Self.approachDuration
    }

    var end: Double {
        writingStart + Self.writingDuration + Self.tipFadeDuration
    }

    var textTime: Double {
        writingStart + Self.writingDuration * Self.textShare
    }

    var pointDiameter: CGFloat {
        layout.lineWidth(at: 0)
    }

    func pen(at time: Double) -> Pen {
        if time >= writingStart {
            let elapsed = Ease.clamp((time - writingStart) / Self.writingDuration)
            let progress = writingCurve.value(at: elapsed)
            let fade = (time - writingStart - Self.writingDuration) / Self.tipFadeDuration
            return Pen(
                center: layout.penPoint(at: progress),
                diameter: layout.lineWidth(at: progress),
                detail: 0,
                progress: progress,
                opacity: 1 - Ease.clamp(fade)
            )
        }

        let shrink = Self.shrinkCurve.value(at: Ease.clamp((time - shrinkStart) / Self.shrinkDuration))
        let body = max(canvas.bodyDiameter, 1)
        let pointScale = max(pointDiameter / body, 0.000_001)
        let scale = exp(log(pointScale) * shrink)
        let fading = Ease.clamp((time - shrinkStart) / (Self.shrinkDuration * 0.55))
        let travel = Self.approachCurve.value(at: Ease.clamp((time - approachStart) / Self.approachDuration))
        return Pen(
            center: bezier(travel),
            diameter: canvas.bodyDiameter * scale,
            detail: 1 - Ease.smoothstep(fading),
            progress: 0,
            opacity: 1
        )
    }

    private func bezier(_ t: Double) -> CGPoint {
        let (p0, p1, p2, p3) = approach
        let t = CGFloat(t)
        let u = 1 - t
        let a = u * u * u
        let b = 3 * u * u * t
        let c = 3 * u * t * t
        let d = t * t * t
        return CGPoint(
            x: a * p0.x + b * p1.x + c * p2.x + d * p3.x,
            y: a * p0.y + b * p1.y + c * p2.y + d * p3.y
        )
    }
}
