// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import SwiftUI

nonisolated struct MarkBloom: Sendable {
    static let swellDuration = 0.45
    static let apertureStart = 0.15
    static let apertureDuration = 0.45
    static let pulseStart = 0.15
    static let pulseDuration = 0.7
    static let pulseSize = 0.05
    static let textStart = 0.5
    static let end = 1.0

    let layout: HelloLayout
    let center: CGPoint
    let seedDiameter: CGFloat
    let fullDiameter: CGFloat
    let pointDiameter: CGFloat

    init(canvas: IntroCanvas) {
        layout = HelloLayout.resting(in: canvas)
        center = canvas.graphicCenter
        seedDiameter = canvas.seed.diameter
        fullDiameter = canvas.markDimension * canvas.bodyDiameterRatio
        pointDiameter = layout.lineWidth(at: 1)
    }

    func glassFrame(at time: Double) -> GlassFrame {
        let swell = Ease.smoother(time / Self.swellDuration)
        let pulse = Self.pulse(at: time)
        let diameter = (seedDiameter + (fullDiameter - seedDiameter) * CGFloat(swell)) * CGFloat(1 + Self.pulseSize * pulse)
        var frame = GlassFrame()
        frame.markCenter = center
        frame.markGrowth = Double((diameter - pointDiameter) / max(fullDiameter - pointDiameter, 1))
        frame.apertureOpening = Ease.smoothstep((time - Self.apertureStart) / Self.apertureDuration)
        return frame
    }

    static func pulse(at time: Double) -> Double {
        let progress = (time - pulseStart) / pulseDuration
        guard progress > 0, progress < 1 else {
            return 0
        }
        let swell = sin(Double.pi * progress)
        return swell * swell * (1 - progress) * 1.8
    }
}
