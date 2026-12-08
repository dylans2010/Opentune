// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import SwiftUI

nonisolated struct RestMotion: PageMotion {
    let context: IntroContext

    static func continues(from handoff: IntroHandoff) -> Bool {
        false
    }

    static var arrivesEmpty: Bool {
        true
    }

    init(entry: IntroEntry, context: IntroContext) {
        self.context = context
    }

    var settleTime: Double {
        0
    }

    var textTime: Double {
        0
    }

    var absorbsSeed: Bool {
        true
    }

    func frame(at time: Double, interaction: IntroInteraction) -> IntroFrame {
        IntroFrame()
    }
}
