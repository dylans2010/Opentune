// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import SwiftUI

public struct GlassIntroMark {
    public var bodyDiameterRatio: CGFloat
    public var bodyColor: Color
    public var light: UnitPoint

    let outline: GlassIntroMarkOutline
    let content: @MainActor () -> AnyView

    public static func symbol(_ name: String, color: Color = .accentColor) -> GlassIntroMark {
        GlassIntroMark(
            bodyDiameterRatio: GlassIntroMarkOutline.symbolBodyRatio,
            bodyColor: .white,
            light: .center,
            outline: .symbol(name),
            content: { AnyView(SymbolMarkView(symbol: name, color: color)) }
        )
    }

    public static var standard: GlassIntroMark {
        GlassIntroMark(
            bodyDiameterRatio: StandardMark.pearlRatio,
            bodyColor: .white,
            light: StandardMark.light,
            outline: .standard,
            content: { AnyView(StandardMarkView()) }
        )
    }

    public static func custom<Content: View>(
        bodyDiameterRatio: CGFloat = 0.76,
        bodyColor: Color = .white,
        light: UnitPoint = .center,
        outline: @escaping @Sendable (_ rect: CGRect, _ opening: CGFloat) -> Path,
        @ViewBuilder view: @escaping @MainActor () -> Content
    ) -> GlassIntroMark {
        GlassIntroMark(
            bodyDiameterRatio: bodyDiameterRatio,
            bodyColor: bodyColor,
            light: light,
            outline: .custom(bodyDiameterRatio: bodyDiameterRatio, outline),
            content: { AnyView(view()) }
        )
    }

    var symbolName: String? {
        if case .symbol(let name) = outline.kind {
            return name
        }
        return nil
    }
}

public struct GlassIntroMarkView: View {
    private let mark: GlassIntroMark

    public init(_ mark: GlassIntroMark) {
        self.mark = mark
    }

    public var body: some View {
        mark.content()
            .aspectRatio(1, contentMode: .fit)
            .accessibilityHidden(true)
    }
}

nonisolated struct GlassIntroMarkOutline: Sendable {
    enum Kind: Sendable {
        case symbol(String)
        case custom(@Sendable (CGRect, CGFloat) -> Path)
    }

    static let symbolBodyRatio: CGFloat = 0.76
    static let symbolSideRatio: CGFloat = 0.36

    let kind: Kind
    let bodyDiameterRatio: CGFloat

    static func symbol(_ name: String) -> GlassIntroMarkOutline {
        GlassIntroMarkOutline(kind: .symbol(name), bodyDiameterRatio: symbolBodyRatio)
    }

    static let standard = GlassIntroMarkOutline.custom(bodyDiameterRatio: StandardMark.pearlRatio) { rect, opening in
        StandardMark.outline(in: rect, opening: opening)
    }

    static func custom(
        bodyDiameterRatio: CGFloat,
        _ outline: @escaping @Sendable (CGRect, CGFloat) -> Path
    ) -> GlassIntroMarkOutline {
        GlassIntroMarkOutline(kind: .custom(outline), bodyDiameterRatio: bodyDiameterRatio)
    }

    func path(in rect: CGRect, apertureOpening: CGFloat, symbolOutline: Path?) -> Path {
        let opening = min(max(apertureOpening, 0), 1)
        switch kind {
        case .custom(let outline):
            return outline(rect, opening)
        case .symbol:
            let dimension = min(rect.width, rect.height)
            let center = CGPoint(x: rect.midX, y: rect.midY)
            let diameter = dimension * bodyDiameterRatio
            let body = Path(ellipseIn: CGRect(
                x: center.x - diameter / 2,
                y: center.y - diameter / 2,
                width: diameter,
                height: diameter
            ))
            guard opening > 0, let symbolOutline else {
                return body
            }
            let side = dimension * Self.symbolSideRatio * opening
            let symbol = symbolOutline.applying(
                CGAffineTransform(translationX: center.x, y: center.y)
                    .scaledBy(x: side, y: side)
            )
            return body.subtracting(symbol)
        }
    }
}

private struct SymbolMarkView: View {
    let symbol: String
    let color: Color

    var body: some View {
        GeometryReader { proxy in
            let dimension = min(proxy.size.width, proxy.size.height)
            ZStack {
                Circle()
                    .fill(LinearGradient(
                        colors: [Color.white, Color(white: 0.9)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ))
                    .frame(
                        width: dimension * GlassIntroMarkOutline.symbolBodyRatio,
                        height: dimension * GlassIntroMarkOutline.symbolBodyRatio
                    )
                    .shadow(color: .black.opacity(0.08), radius: dimension * 0.012, y: dimension * 0.014)
                Image(systemName: symbol)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(color.gradient)
                    .frame(
                        width: dimension * GlassIntroMarkOutline.symbolSideRatio,
                        height: dimension * GlassIntroMarkOutline.symbolSideRatio
                    )
            }
            .frame(width: dimension, height: dimension)
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}
