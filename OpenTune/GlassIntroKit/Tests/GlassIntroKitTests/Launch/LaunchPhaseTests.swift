// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import Testing
@testable import GlassIntroKit

@Suite struct LaunchPhaseTests {
    @Test func contentStaysCoveredUntilTheStageCloses() {
        for phase in LaunchPresentationPhase.allCases {
            let presentation = LaunchWorkspacePresentation(phase: phase, reducesMotion: false)
            let isCovered = phase.rawValue < LaunchPresentationPhase.logo.rawValue
            #expect(presentation.workspaceCoverOpacity == (isCovered ? 1 : 0))
            #expect(presentation.workspaceOpacity == (isCovered ? 0 : 1))
        }
    }

    @Test func theAppIsUsableOnlyOnceTheMarkHasGone() {
        for phase in LaunchPresentationPhase.allCases {
            let full = LaunchWorkspacePresentation(phase: phase, reducesMotion: false)
            #expect(full.isWorkspaceAvailable == (phase == .complete))

            let reduced = LaunchWorkspacePresentation(phase: phase, reducesMotion: true)
            let gone = phase.rawValue >= LaunchPresentationPhase.handoff.rawValue
            #expect(reduced.isWorkspaceAvailable == gone)
        }
    }

    @Test func reduceMotionShowsNoGlass() {
        for phase in LaunchPresentationPhase.allCases {
            let presentation = LaunchWorkspacePresentation(phase: phase, reducesMotion: true)
            #expect(presentation.frostedGlassOpacity == 0)
        }
    }

    @Test func windowChromeStaysHiddenWhileTheIntroPlays() {
        for reducesMotion in [false, true] {
            for phase in LaunchPresentationPhase.allCases {
                let presentation = LaunchWorkspacePresentation(phase: phase, reducesMotion: reducesMotion)
                let returned = phase.rawValue >= (reducesMotion ? LaunchPresentationPhase.handoff : .settling).rawValue
                #expect(presentation.hidesWindowChrome == !returned)
            }
            #expect(LaunchWorkspacePresentation(phase: .logo, reducesMotion: reducesMotion).hidesWindowChrome)
        }
    }

    @Test(arguments: [(false, false), (true, false), (false, true), (true, true)])
    func accessibilitySettingsCombine(reducesMotion: Bool, reducesTransparency: Bool) {
        for phase in LaunchPresentationPhase.allCases {
            let presentation = LaunchWorkspacePresentation(
                phase: phase,
                reducesMotion: reducesMotion,
                reducesTransparency: reducesTransparency
            )
            let withoutTransparency = LaunchWorkspacePresentation(phase: phase, reducesMotion: reducesMotion)

            #expect(presentation.restsOnSolidSurface == reducesTransparency)
            let showsSurface = !reducesMotion && (phase == .logo || phase == .settling)
            #expect(presentation.frostedGlassOpacity == (showsSurface ? 1 : 0))
            #expect(presentation.workspaceCoverOpacity == withoutTransparency.workspaceCoverOpacity)
            #expect(presentation.workspaceOpacity == withoutTransparency.workspaceOpacity)
            #expect(presentation.isWorkspaceAvailable == withoutTransparency.isWorkspaceAvailable)
            #expect(presentation.hidesWindowChrome == withoutTransparency.hidesWindowChrome)
        }
    }

    @Test func settledStageMatchesEachPhase() {
        #expect(OpeningStageProperties.settled(at: .background) == OpeningStageProperties())
        #expect(!OpeningStageProperties.settled(at: .construction).convertToLogo)
        #expect(OpeningStageProperties.settled(at: .logo).convertToLogo)
        #expect(!OpeningStageProperties.settled(at: .settling).dissolvesMark)
        #expect(OpeningStageProperties.settled(at: .complete).dissolvesMark)
    }
}
