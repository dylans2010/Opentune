// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import SwiftUI

nonisolated struct GraphNodeFrame: Identifiable, Sendable {
    let id: Int
    let symbol: String
    let rect: CGRect
    let cornerRadius: CGFloat
    let symbolOpacity: Double
    let symbolScale: CGFloat
    let symbolSize: CGFloat
}

nonisolated struct GraphFrame: Sendable {
    var orbDiameter: CGFloat = 0
    var lensDiameter: CGFloat?
    var sceneOpacity: Double = 1
    var wires: [Path] = []
    var beads: [CGPoint] = []
    var beadDiameters: [CGFloat] = []
    var nodes: [GraphNodeFrame] = []
}
