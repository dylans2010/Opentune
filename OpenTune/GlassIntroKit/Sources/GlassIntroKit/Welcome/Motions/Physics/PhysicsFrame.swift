// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import SwiftUI

nonisolated struct PhysicsNodeFrame: Identifiable, Sendable {
    let id: Int
    let symbol: String
    let center: CGPoint
    let angle: Double
    let size: CGSize
    let cornerRadius: CGFloat
    let symbolSize: CGFloat
}

nonisolated struct PhysicsParticle: Sendable {
    let center: CGPoint
    let diameter: CGFloat
    let opacity: Double
}

nonisolated struct PhysicsFrame: Sendable {
    var wires: [Path] = []
    var nodes: [PhysicsNodeFrame] = []
    var platformCenter: CGPoint = .zero
    var platformWidth: CGFloat = 0
    var particles: [PhysicsParticle] = []
    var beads: [CGPoint] = []
    var beadDiameter: CGFloat = 0
}
