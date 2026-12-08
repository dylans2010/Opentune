// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import SwiftUI

nonisolated struct IntroCanvas: Equatable, Sendable {
    static let graphicHeight: CGFloat = 0.36

    let size: CGSize
    let bodyDiameterRatio: CGFloat
    let stageBottom: CGFloat?

    init(size: CGSize, bodyDiameterRatio: CGFloat, stageBottom: CGFloat? = nil) {
        self.size = CGSize(width: max(size.width, 1), height: max(size.height, 1))
        self.bodyDiameterRatio = bodyDiameterRatio
        self.stageBottom = stageBottom
    }

    var center: CGPoint {
        CGPoint(x: size.width / 2, y: size.height / 2)
    }

    var graphicCenter: CGPoint {
        guard let stageBottom else {
            return CGPoint(x: size.width / 2, y: size.height * Self.graphicHeight)
        }
        let top = min(max(size.height * 0.06, 24), 64)
        let middle = (top + stageBottom - 24) / 2
        return CGPoint(
            x: size.width / 2,
            y: min(max(middle, size.height * 0.3), size.height * 0.45)
        )
    }

    var isCompact: Bool {
        size.width < 640
    }

    var markDimension: CGFloat {
        OpeningStage.markDimension(in: size)
    }

    var bodyDiameter: CGFloat {
        markDimension * bodyDiameterRatio - 2
    }

    func coveringDiameter(around point: CGPoint) -> CGFloat {
        let reach = max(
            hypot(point.x, point.y),
            hypot(size.width - point.x, point.y),
            hypot(point.x, size.height - point.y),
            hypot(size.width - point.x, size.height - point.y)
        )
        return reach * 2 + 80
    }

    var seed: GlassSeed {
        GlassSeed(center: graphicCenter, diameter: bodyDiameter)
    }
}

nonisolated struct GlassSeed: Equatable, Sendable {
    static let pieceID = "seed"

    var center: CGPoint
    var diameter: CGFloat

    var rect: CGRect {
        CGRect(
            x: center.x - diameter / 2,
            y: center.y - diameter / 2,
            width: diameter,
            height: diameter
        )
    }

    func piece(scale: CGFloat = 1) -> GlassPiece {
        let side = diameter * max(scale, 0)
        return GlassPiece(
            id: Self.pieceID,
            path: Path(ellipseIn: CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side))
        )
    }
}
