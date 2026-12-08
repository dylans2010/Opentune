// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import SwiftUI

struct OpeningStage: View {
    let properties: OpeningStageProperties
    let canvasSize: CGSize
    let mark: GlassIntroMark
    var tint = Color.accentColor

    private let foregroundColor = Color.white

    var body: some View {
        let isLogo = properties.convertToLogo

        ZStack {
            stage
                .frame(width: canvasSize.width, height: canvasSize.height)
                .mask {
                    Circle()
                        .frame(width: stageDiameter, height: stageDiameter)
                }

            GlassIntroMarkView(mark)
                .frame(width: markDimension, height: markDimension)
                .compositingGroup()
                .animation(.easeOut(duration: 0.70).delay(0.30)) {
                    $0
                        .blur(radius: isLogo ? 0 : 24)
                        .scaleEffect(isLogo ? 1 : 0.92)
                        .opacity(isLogo ? 1 : 0)
                }
        }
        .frame(
            width: isLogo ? markDimension : canvasSize.width,
            height: isLogo ? markDimension : canvasSize.height
        )
        .position(canvasCenter)
        .opacity(properties.dissolvesMark ? 0 : 1)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var stage: some View {
        ZStack {
            ZStack {
                Circle()
                    .fill(tint.gradient)
                Circle()
                    .fill(Color.white)
                    .scaleEffect(properties.whitensStage ? 1 : 0)
            }
            .scaleEffect(properties.animateMainCircle ? coveringScale : 0)
            .opacity(properties.dissolvesMark ? 0 : 1)

            gridLines

            circlesView

            circleStrokesView

            diagonalLines
        }
    }

    private var canvasCenter: CGPoint {
        CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
    }

    private var shortSide: CGFloat {
        max(min(canvasSize.width, canvasSize.height), 1)
    }

    private var designScale: CGFloat {
        max(shortSide / 400, 1)
    }

    private var coveringScale: CGFloat {
        hypot(canvasSize.width, canvasSize.height) / shortSide * 1.04
    }

    private var markDimension: CGFloat {
        Self.markDimension(in: canvasSize)
    }

    nonisolated static func markDimension(in canvasSize: CGSize) -> CGFloat {
        min(200, max(min(canvasSize.width, canvasSize.height), 1) * 0.45)
    }

    private var logoDiameter: CGFloat {
        markDimension * mark.bodyDiameterRatio - 2
    }

    private var stageDiameter: CGFloat {
        properties.convertToLogo
            ? logoDiameter
            : hypot(canvasSize.width, canvasSize.height) + 2
    }

    private var circlesView: some View {
        let scale = designScale

        return ZStack {
            ForEach(1...4, id: \.self) { index in
                let rotation = Double(index) / 4 * 360
                let extraRotation: Double = properties.positionCircles ? 20 : 0
                let extraOffset: CGFloat = index % 2 != 0 ? 40 : -20

                Circle()
                    .fill(foregroundColor)
                    .frame(
                        width: properties.circleSize * scale,
                        height: properties.circleSize * scale
                    )
                    .animation(.easeOut(duration: 0.06).delay(0.60)) {
                        $0.opacity(properties.positionCircles ? 0 : 1)
                    }
                    .offset(
                        x: (properties.positionCircles
                            ? 120 + extraOffset
                            : properties.circleOffset) * scale
                    )
                    .rotationEffect(.degrees(rotation + extraRotation))
                    .animation(.easeIn(duration: 0.30).delay(0.30)) {
                        $0.rotationEffect(.degrees(properties.positionCircles ? 12 : 0))
                    }
            }
        }
        .compositingGroup()
        .scaleEffect(properties.circleScale)
    }

    private var ringStroke: StrokeStyle {
        StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round)
    }

    private var circleStrokesView: some View {
        let scale = designScale
        let isClearing = properties.whitensStage

        return ZStack {
            Circle()
                .trim(from: 0, to: properties.animateStrokes ? 1 : 0)
                .stroke(foregroundColor, style: ringStroke)
                .frame(width: 70 * scale, height: 70 * scale)
                .scaleEffect(isClearing ? 2 : 1)

            ForEach(1...4, id: \.self) { index in
                let rotation = Double(index) / 4 * 360
                let extraRotation = 20.0 + 12.0
                let extraOffset: CGFloat = index % 2 != 0 ? 120 : 0
                let isFaded = index == 3 || index == 4

                let progress: Double = properties.animateStrokes ? 1 : 0

                ZStack {
                    OpeningRingArc(progress: progress)
                        .stroke(foregroundColor.opacity(isFaded ? 0.3 : 1), style: ringStroke)
                    OpeningRingTip(progress: progress, diameter: 5 * scale)
                        .fill(foregroundColor)
                }
                .frame(
                    width: (200 + extraOffset) * scale,
                    height: (200 + extraOffset) * scale
                )
                .rotationEffect(.degrees(rotation + extraRotation))
            }
        }
        .compositingGroup()
        .scaleEffect(isClearing ? 1.3 : 1)
        .animation(constructionExit) {
            $0.opacity(isClearing ? 0 : 1)
        }
    }

    private var gridLines: some View {
        ZStack {
            HStack(spacing: 0) {
                ForEach(1...5, id: \.self) { index in
                    Rectangle()
                        .fill(foregroundColor.tertiary)
                        .frame(width: 1, height: properties.animateGridLines ? nil : 0)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .scaleEffect(y: index == 2 || index == 4 ? -1 : 1)
                        .animation(guideAnimation(index: index), value: properties.animateGridLines)
                }
            }

            VStack(spacing: 0) {
                ForEach(1...5, id: \.self) { index in
                    Rectangle()
                        .fill(foregroundColor.tertiary)
                        .frame(width: properties.animateGridLines ? nil : 0, height: 1)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        .scaleEffect(x: index == 2 || index == 4 ? -1 : 1)
                        .animation(guideAnimation(index: index), value: properties.animateGridLines)
                }
            }
        }
        .compositingGroup()
        .animation(constructionExit) {
            $0.opacity(properties.whitensStage ? 0 : 1)
        }
    }

    private func guideAnimation(index: Int) -> Animation {
        .openingDrawing(duration: 0.80).delay(Double(index - 1) * 0.06)
    }

    private var diagonalLines: some View {
        let cornerDegrees = atan2(canvasSize.width, canvasSize.height) * 180 / .pi
        let overhang = (hypot(canvasSize.width, canvasSize.height) - canvasSize.height) / 2 + 20

        return ZStack {
            ForEach(Array([-cornerDegrees, cornerDegrees].enumerated()), id: \.offset) { index, degrees in
                Rectangle()
                    .fill(foregroundColor.tertiary)
                    .frame(width: 1, height: properties.animateDiagonalLines ? nil : 0)
                    .animation(
                        .openingDrawing(duration: 0.55).delay(Double(index) * 0.08),
                        value: properties.animateDiagonalLines
                    )
                    .padding(.vertical, -overhang)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .rotationEffect(.degrees(degrees))
            }
        }
        .compositingGroup()
        .animation(constructionExit) {
            $0.opacity(properties.whitensStage ? 0 : 1)
        }
    }

    private var constructionExit: Animation {
        .easeOut(duration: 0.30)
    }
}
