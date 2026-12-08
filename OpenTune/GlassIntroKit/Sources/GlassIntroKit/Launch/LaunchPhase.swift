// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import SwiftUI

nonisolated enum LaunchPresentationPhase: Int, CaseIterable, Sendable {
    case background
    case construction
    case logo
    case settling
    case handoffApproach
    case handoff
    case complete
}

nonisolated struct LaunchWorkspacePresentation: Equatable, Sendable {
    let phase: LaunchPresentationPhase
    let reducesMotion: Bool
    var reducesTransparency = false

    var workspaceCoverOpacity: Double {
        phase.rawValue >= LaunchPresentationPhase.logo.rawValue ? 0 : 1
    }

    var restsOnSolidSurface: Bool {
        reducesTransparency
    }

    var frostedGlassOpacity: Double {
        guard !reducesMotion else {
            return 0
        }
        return phase == .logo || phase == .settling ? 1 : 0
    }

    var hidesWindowChrome: Bool {
        let returns: LaunchPresentationPhase = reducesMotion ? .handoff : .settling
        return phase.rawValue < returns.rawValue
    }

    var isWorkspaceAvailable: Bool {
        reducesMotion
            ? phase.rawValue >= LaunchPresentationPhase.handoff.rawValue
            : phase == .complete
    }

    var workspaceOpacity: Double {
        if reducesMotion {
            return phase == .background ? 0 : 1
        }
        switch phase {
        case .background, .construction:
            return 0
        case .logo, .settling, .handoffApproach, .handoff, .complete:
            return 1
        }
    }

    var workspaceBlurRadius: CGFloat {
        reducesMotion && phase == .background ? 4 : 0
    }
}

nonisolated extension OpeningStageProperties {
    static func settled(at phase: LaunchPresentationPhase) -> Self {
        guard phase != .background else {
            return Self()
        }
        var properties = Self.closed
        let isClosed = phase.rawValue >= LaunchPresentationPhase.logo.rawValue
        properties.whitensStage = isClosed
        properties.convertToLogo = isClosed
        properties.dissolvesMark =
            phase.rawValue >= LaunchPresentationPhase.handoffApproach.rawValue
        return properties
    }
}
