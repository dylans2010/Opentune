// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import SwiftUI

nonisolated struct OpeningStageProperties: Equatable, Sendable {
    var animateMainCircle = false
    var circleSize: CGFloat = 50
    var circleOffset: CGFloat = 0
    var circleScale: CGFloat = 0
    var positionCircles = false
    var animateStrokes = false
    var animateGridLines = false
    var animateDiagonalLines = false
    var whitensStage = false
    var convertToLogo = false
    var dissolvesMark = false

    static var closed: Self {
        var properties = Self()
        properties.animateMainCircle = true
        properties.circleScale = 1
        properties.circleOffset = 50
        properties.circleSize = 5
        properties.positionCircles = true
        properties.animateStrokes = true
        properties.animateGridLines = true
        properties.animateDiagonalLines = true
        properties.whitensStage = true
        properties.convertToLogo = true
        return properties
    }
}

nonisolated enum OpeningTimeline {
    struct Step: Sendable {
        let delay: Double
        let animation: Animation
        let change: @Sendable (inout OpeningStageProperties) -> Void
    }

    static let construction: [Step] = [
        Step(delay: 1.0, animation: .timingCurve(0.2, 0, 0, 1, duration: 0.80)) {
            $0.animateMainCircle = true
        },
        Step(delay: 0.20, animation: .bouncy(duration: 0.45, extraBounce: 0.15)) {
            $0.circleScale = 1
        },
        Step(delay: 0.28, animation: .bouncy(duration: 0.56)) {
            $0.circleOffset = 50
        },
        Step(delay: 0.11, animation: .bouncy(duration: 0.50)) {
            $0.circleSize = 5
        },
        Step(delay: 0.25, animation: .smooth(duration: 0.50)) {
            $0.positionCircles = true
        },
        Step(delay: 0.60, animation: .openingDrawing(duration: 0.90)) {
            $0.animateStrokes = true
        },
        Step(delay: 0.28, animation: .openingDrawing(duration: 0.60)) {
            $0.animateGridLines = true
        },
        Step(delay: 0.15, animation: .openingDrawing(duration: 0.55)) {
            $0.animateDiagonalLines = true
        },
        Step(delay: 0.35, animation: .timingCurve(0.3, 0, 0.15, 1, duration: 0.55)) {
            $0.whitensStage = true
        },
        Step(delay: 0.62, animation: .timingCurve(0.6, 0, 0.2, 1, duration: 0.85)) {
            $0.convertToLogo = true
        },
    ]
}
