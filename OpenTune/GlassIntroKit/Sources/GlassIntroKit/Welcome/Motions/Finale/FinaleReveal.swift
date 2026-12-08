// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import SwiftUI

nonisolated struct FinaleWordFrame: Identifiable, Sendable {
    let id: Int
    let path: Path
    let blur: CGFloat
    let opacity: Double
}

nonisolated struct FinaleFrame: Sendable {
    var words: [FinaleWordFrame] = []
    var glassMarkGrowth: Double = 0
    var glassMarkOpacity: Double = 0
    var colour: Double = 0
    var glow: Double = 0
    var swell: CGFloat = 1
}

nonisolated struct FinaleReveal: Sendable {
    static let maximumWordCount = 3
    static let wordArrival = 1.4
    static let wordHold = 0.5
    static let wordDeparture = 0.85
    static let wordOverlap = 0.3
    static let lastWordHold = 0.9
    static let firstWordStart = 0.3
    static let colourDuration = 1.1

    private struct Word: Sendable {
        let path: Path
        let origin: CGPoint
        let turnX: Double
        let turnY: Double
        let roll: Double
        let depth: Double
        let hold: Double
    }

    private static let viewingDistance = 1100.0
    private static let departureDepth = -720.0

    private let words: [Word]
    private let center: CGPoint
    let wordStarts: [Double]
    let blackStart: Double
    let glassMarkStart: Double
    let colourStart: Double
    let end: Double

    init(canvasSize: CGSize, lines: [String]) {
        center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
        let compact = canvasSize.width < 640
        let size: CGFloat = compact ? 72 : 124
        let w = canvasSize.width
        let h = canvasSize.height
        let degree = Double.pi / 180
        let leading = [
            (origin: CGPoint(x: w * 0.1, y: h * 0.08), turnX: 28 * degree, turnY: -80 * degree, roll: -24 * degree),
            (origin: CGPoint(x: w * 0.9, y: h * 0.08), turnX: 28 * degree, turnY: 80 * degree, roll: 24 * degree),
        ]
        let room = canvasSize.width * 0.86
        let shown = Array(lines.prefix(Self.maximumWordCount))
        var words: [Word] = []
        for (index, line) in shown.enumerated() {
            let isLast = index == shown.count - 1
            var path = GlassLettering.path(for: line, size: isLast && shown.count > 1 ? size * 0.7 : size)
            if path.boundingRect.width > room {
                let fit = room / path.boundingRect.width
                path = path.applying(CGAffineTransform(scaleX: fit, y: fit))
            }
            if isLast {
                words.append(Word(path: path, origin: CGPoint(x: w * 0.5, y: h * 0.98),
                                  turnX: -82 * degree, turnY: 0, roll: 0, depth: 1800, hold: Self.lastWordHold))
            } else {
                let from = leading[index % leading.count]
                words.append(Word(path: path, origin: from.origin, turnX: from.turnX, turnY: from.turnY,
                                  roll: from.roll, depth: 2200, hold: Self.wordHold))
            }
        }
        self.words = words
        var starts: [Double] = []
        var start = Self.firstWordStart
        for _ in words {
            starts.append(start)
            start += Self.wordArrival + Self.wordHold + Self.wordOverlap
        }
        wordStarts = starts
        let lastArrival = (starts.last ?? 0) + (words.isEmpty ? 0 : Self.wordArrival + Self.lastWordHold)
        blackStart = lastArrival + 0.15
        glassMarkStart = blackStart + 0.7
        colourStart = glassMarkStart + 1.2
        end = colourStart + Self.colourDuration + 0.25
    }

    func frame(at time: Double) -> FinaleFrame {
        var frame = FinaleFrame()
        for (index, word) in words.enumerated() {
            let local = time - wordStarts[index]
            let departureStart = Self.wordArrival + word.hold
            guard local > 0, local < departureStart + Self.wordDeparture else {
                continue
            }
            let travel = Ease.easeOutQuint(local / Self.wordArrival)
            let turn = Ease.easeOutQuint(local / (Self.wordArrival * 1.05))
            var depth = word.depth * (1 - travel)
            var turnX = word.turnX * (1 - turn)
            var turnY = word.turnY * (1 - turn)
            let roll = word.roll * (1 - turn)
            var blur = 24 * (1 - Ease.smoother(local / (Self.wordArrival * 0.8)))
            var opacity = Ease.smoother(local / (Self.wordArrival * 0.45))
            let departure = Ease.easeIn((local - departureStart) / Self.wordDeparture)
            depth += Self.departureDepth * departure
            turnY += (index == 1 ? -1 : 1) * 0.12 * departure
            turnX += 0.06 * departure
            blur += 28 * departure
            opacity *= 1 - Ease.smoother((local - departureStart) / Self.wordDeparture)
            let position = CGPoint(
                x: word.origin.x + (center.x - word.origin.x) * travel,
                y: word.origin.y + (center.y - word.origin.y) * travel
            )
            frame.words.append(FinaleWordFrame(
                id: index,
                path: GlassLettering.project(
                    word.path,
                    turnX: turnX,
                    turnY: turnY,
                    roll: roll,
                    depth: depth,
                    distance: Self.viewingDistance,
                    position: position
                ),
                blur: blur,
                opacity: opacity
            ))
        }

        let glassTime = time - glassMarkStart
        if glassTime > 0 {
            frame.glassMarkGrowth = Ease.spring(glassTime, period: 1.0, damping: 0.8)
            frame.glassMarkOpacity = 1
        }
        let colourTime = time - colourStart
        if colourTime > 0 {
            frame.colour = Ease.smoother(colourTime / Self.colourDuration)
            frame.glassMarkOpacity = 1 - Ease.smoother((colourTime - 0.45) / 0.6)
            let bloom = min(max(colourTime / Self.colourDuration, 0), 1)
            frame.glow = sin(bloom * .pi) * 0.75
            frame.swell = 1 + 0.05 * CGFloat(sin(bloom * .pi))
        }
        return frame
    }
}
