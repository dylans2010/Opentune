// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import SwiftUI

struct WelcomeContent {
    let pages: [GlassIntroPage]
    let mark: GlassIntroMark
    let finale: [String]
    let startTitle: Text
    let startButton: Text
    let continueButton: Text
    let onEvent: (@MainActor (GlassIntroEvent) -> Void)?

    init(_ intro: GlassIntro) {
        onEvent = intro.onEvent
        pages = intro.pages
        mark = intro.mark
        finale = Array(intro.finale.prefix(FinaleReveal.maximumWordCount))
        startTitle = intro.startTitle
        startButton = intro.startButton
        continueButton = intro.continueButton
    }

    var readyIndex: Int {
        pages.count
    }

    var pageCount: Int {
        pages.count + 1
    }

    func picture(at index: Int) -> IntroPicture {
        index < pages.count ? .page(pages[index].visual) : .rest
    }

    func centerSymbol(at index: Int) -> String? {
        guard index < pages.count, pages[index].visual == .symbols else {
            return nil
        }
        return pages[index].centerSymbol ?? mark.symbolName
    }

    func sceneLook(at index: Int) -> SceneLook {
        guard index < pages.count, pages[index].visual == .scene else {
            return .standard
        }
        let page = pages[index]
        return SceneLook(page.scene, customPage: page.customContent == nil ? nil : index)
    }

    func context(
        page index: Int,
        canvas: IntroCanvas,
        outlines: [String: Path],
        textTop: CGFloat?
    ) -> IntroContext {
        IntroContext(
            canvas: canvas,
            markOutline: mark.outline,
            outlines: outlines,
            page: index,
            symbols: index < pages.count ? pages[index].symbols : [],
            centerSymbol: centerSymbol(at: index),
            graph: index < pages.count ? pages[index].graph : nil,
            scene: sceneLook(at: index),
            markSymbol: mark.symbolName,
            words: finale,
            textTop: textTop ?? canvas.size.height * 0.7
        )
    }

    var tracedSymbols: [String] {
        var names: [String] = []
        if let symbol = mark.symbolName {
            names.append(symbol)
        }
        for index in pages.indices where pages[index].visual == .symbols {
            if let center = centerSymbol(at: index) {
                names.append(center)
            }
            names.append(contentsOf: pages[index].symbols)
        }
        var seen = Set<String>()
        return names.filter { seen.insert($0).inserted }
    }
}
