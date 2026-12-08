// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

nonisolated enum WelcomeOutcome: Equatable, Sendable {
    case finished
    case skipped
    case interrupted

    var recordsWelcome: Bool {
        switch self {
        case .finished, .skipped:
            true
        case .interrupted:
            false
        }
    }
}

extension GlassIntro {
    func record(_ outcome: WelcomeOutcome) {
        if outcome.recordsWelcome {
            storage.hasSeenWelcome = true
        }
    }
}
