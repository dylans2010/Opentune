// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import SwiftUI

nonisolated extension ScatterBubbleFrame {
    func glassPiece(outline: Path?) -> GlassPiece {
        let rect = CGRect(
            x: center.x - diameter / 2,
            y: center.y - diameter / 2,
            width: diameter,
            height: diameter
        )
        return GlassPiece(
            id: "bubble.\(id)",
            path: SymbolGlassShape(outline: outline).path(in: rect),
            blur: blur
        )
    }
}
