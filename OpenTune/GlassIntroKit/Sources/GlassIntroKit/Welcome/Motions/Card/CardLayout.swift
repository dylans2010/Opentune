// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import SwiftUI

nonisolated struct CardLayout: Equatable, Sendable {
    static let cornerRadius: CGFloat = 28
    static let margin: CGFloat = 24
    static let minimumHeight: CGFloat = 80

    let rect: CGRect

    init(canvas: IntroCanvas, textTop: CGFloat) {
        let width = min(canvas.size.width * 0.72, 520)
        let wanted = min(canvas.size.height * 0.4, 320)
        let room = textTop - Self.margin - Self.margin
        let height = max(min(wanted, room), Self.minimumHeight)
        let lowest = textTop - Self.margin - height
        let top = max(Self.margin, min(canvas.graphicCenter.y - height / 2, lowest))
        rect = CGRect(x: (canvas.size.width - width) / 2, y: top, width: width, height: height)
    }

    func rect(from seed: GlassSeed, progress: Double) -> CGRect {
        let center = Ease.lerp(seed.center, CGPoint(x: rect.midX, y: rect.midY), progress)
        let width = max(Ease.lerp(seed.diameter, rect.width, progress), 0)
        let height = max(Ease.lerp(seed.diameter, rect.height, progress), 0)
        return CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
    }

    func cornerRadius(of rect: CGRect, from seed: GlassSeed, progress: Double) -> CGFloat {
        let radius = Ease.lerp(seed.diameter / 2, Self.cornerRadius, progress)
        return max(min(radius, min(rect.width, rect.height) / 2), 0)
    }
}
