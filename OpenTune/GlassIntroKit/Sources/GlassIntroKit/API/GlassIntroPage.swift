// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import SwiftUI

public struct GlassIntroPage {
    nonisolated public enum Visual: CaseIterable, Hashable, Sendable {
        case greeting
        case mark
        case symbols
        case scene
        case graph
        case physics
        case icon
        case card
    }

    public let visual: Visual
    public let title: Text
    public let message: Text
    public let symbols: [String]
    public let centerSymbol: String?
    public private(set) var graph: GlassIntroGraph?
    public private(set) var scene = GlassIntroScene()
    public private(set) var background: GlassIntroBackground = .automatic
    public private(set) var continueButton: Text?
    let customContent: (@MainActor () -> AnyView)?

    public init(
        _ visual: Visual,
        title: Text,
        message: Text,
        symbols: [String] = [],
        centerSymbol: String? = nil
    ) {
        self.init(visual, title: title, message: message, symbols: symbols, centerSymbol: centerSymbol, customContent: nil)
    }

    init(
        _ visual: Visual,
        title: Text,
        message: Text,
        symbols: [String],
        centerSymbol: String?,
        customContent: (@MainActor () -> AnyView)?
    ) {
        self.visual = visual
        self.title = title
        self.message = message
        self.symbols = symbols.isEmpty ? Self.defaultSymbols(for: visual) : symbols
        self.centerSymbol = centerSymbol
        self.customContent = customContent
        if visual == .graph {
            graph = .branching(self.symbols)
        }
    }

    public static func greeting(_ title: LocalizedStringKey, message: LocalizedStringKey) -> Self {
        Self(.greeting, title: Text(title), message: Text(message))
    }

    public static func mark(_ title: LocalizedStringKey, message: LocalizedStringKey) -> Self {
        Self(.mark, title: Text(title), message: Text(message))
    }

    public static func symbols(
        _ title: LocalizedStringKey,
        message: LocalizedStringKey,
        symbols: [String] = defaultScatterSymbols,
        center: String? = nil
    ) -> Self {
        Self(.symbols, title: Text(title), message: Text(message), symbols: symbols, centerSymbol: center)
    }

    public static func scene(
        _ title: LocalizedStringKey,
        message: LocalizedStringKey,
        scene: GlassIntroScene = GlassIntroScene()
    ) -> Self {
        var page = Self(.scene, title: Text(title), message: Text(message))
        page.scene = scene
        return page
    }

    public static func scene<Content: View>(
        _ title: LocalizedStringKey,
        message: LocalizedStringKey,
        @ViewBuilder content: @escaping @MainActor () -> Content
    ) -> Self {
        Self(
            .scene,
            title: Text(title),
            message: Text(message),
            symbols: [],
            centerSymbol: nil,
            customContent: { AnyView(content()) }
        )
    }

    public static func graph(
        _ title: LocalizedStringKey,
        message: LocalizedStringKey,
        nodes: [String] = defaultNodeSymbols
    ) -> Self {
        Self(.graph, title: Text(title), message: Text(message), symbols: nodes)
    }

    public static func graph(
        _ title: LocalizedStringKey,
        message: LocalizedStringKey,
        graph: GlassIntroGraph
    ) -> Self {
        var page = Self(.graph, title: Text(title), message: Text(message), symbols: graph.nodes)
        if !graph.nodes.isEmpty {
            page.graph = graph
        }
        return page
    }

    public static func physics(
        _ title: LocalizedStringKey,
        message: LocalizedStringKey,
        nodes: [String] = defaultNodeSymbols
    ) -> Self {
        Self(.physics, title: Text(title), message: Text(message), symbols: nodes)
    }

    public static func icon(
        _ title: LocalizedStringKey,
        message: LocalizedStringKey,
        symbol: String = "shippingbox.fill",
        badge: String = "checkmark"
    ) -> Self {
        Self(.icon, title: Text(title), message: Text(message), symbols: [symbol, badge])
    }

    public static func card<Content: View>(
        _ title: LocalizedStringKey,
        message: LocalizedStringKey,
        @ViewBuilder content: @escaping @MainActor () -> Content
    ) -> Self {
        Self(
            .card,
            title: Text(title),
            message: Text(message),
            symbols: [],
            centerSymbol: nil,
            customContent: { AnyView(content()) }
        )
    }

    public func background(_ background: GlassIntroBackground) -> Self {
        var page = self
        page.background = background
        return page
    }

    public func continueButton(_ label: Text) -> Self {
        var page = self
        page.continueButton = label
        return page
    }

    nonisolated public static let defaultScatterSymbols = [
        "paintbrush.pointed.fill", "music.note", "photo.fill", "map.fill", "gamecontroller.fill",
        "globe.americas.fill", "bolt.fill", "leaf.fill", "star.fill",
        "cpu.fill", "cube.transparent.fill", "square.stack.3d.up.fill", "hand.tap.fill",
        "keyboard.fill", "sparkles", "wand.and.stars",
    ]

    nonisolated public static let defaultNodeSymbols = ["arrow.triangle.branch", "rotate.3d.fill", "speaker.wave.2.fill"]

    nonisolated static func defaultSymbols(for visual: Visual) -> [String] {
        switch visual {
        case .symbols:
            defaultScatterSymbols
        case .graph, .physics:
            defaultNodeSymbols
        case .icon:
            ["shippingbox.fill", "checkmark"]
        case .greeting, .mark, .scene, .card:
            []
        }
    }
}

public enum GlassIntroBackground {
    case automatic
    case color(Color)
    case image(Image)
}
