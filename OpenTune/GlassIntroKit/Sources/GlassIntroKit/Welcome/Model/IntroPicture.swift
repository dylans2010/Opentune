// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import SwiftUI

nonisolated protocol PageMotion: IntroMotion {
    static func continues(from handoff: IntroHandoff) -> Bool
    static var arrivesEmpty: Bool { get }
    init(entry: IntroEntry, context: IntroContext)
}

nonisolated extension PageMotion {
    static var arrivesEmpty: Bool {
        false
    }
}

nonisolated enum IntroPicture: Equatable, Sendable {
    case launch
    case page(GlassIntroPage.Visual)
    case rest
    case finale

    var motionType: any PageMotion.Type {
        switch self {
        case .launch:
            LaunchMotion.self
        case .page(.greeting):
            GreetingMotion.self
        case .page(.mark):
            MarkMotion.self
        case .page(.symbols):
            SymbolsMotion.self
        case .page(.scene):
            SceneMotion.self
        case .page(.graph):
            GraphMotion.self
        case .page(.physics):
            PhysicsMotion.self
        case .page(.icon):
            IconMotion.self
        case .page(.card):
            CardMotion.self
        case .rest:
            RestMotion.self
        case .finale:
            FinaleMotion.self
        }
    }

    func continues(from handoff: IntroHandoff) -> Bool {
        motionType.continues(from: handoff)
    }

    var arrivesEmpty: Bool {
        motionType.arrivesEmpty
    }

    func motion(entry: IntroEntry, context: IntroContext) -> any IntroMotion {
        motionType.init(entry: entry, context: context)
    }
}
