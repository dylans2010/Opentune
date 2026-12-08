// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import SwiftUI
#if os(macOS)
import AppKit
#endif

struct LaunchSequenceView: View {
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @Environment(\.accessibilityReduceTransparency) private var accessibilityReduceTransparency

    let intro: GlassIntro
    let mode: LaunchSequenceMode
    let canvasSize: CGSize
    let presentsWelcome: Bool
    let skipRequest: Int
    @Binding var phase: LaunchPresentationPhase
    @Binding var isWelcomePlaying: Bool
    let onCompletion: @MainActor () -> Void

    @State private var stage: OpeningStageProperties
    @State private var sequenceGeneration = 0
    @State private var hasCompleted = false
    @State private var isPresentingWelcome = false
    @State private var welcomeContinuation: CheckedContinuation<Void, Never>?
    @State private var isMarkShown: Bool

    init(
        intro: GlassIntro,
        mode: LaunchSequenceMode,
        canvasSize: CGSize,
        presentsWelcome: Bool,
        skipRequest: Int,
        phase: Binding<LaunchPresentationPhase>,
        isWelcomePlaying: Binding<Bool>,
        onCompletion: @escaping @MainActor () -> Void
    ) {
        self.intro = intro
        self.mode = mode
        self.canvasSize = canvasSize
        self.presentsWelcome = presentsWelcome
        self.skipRequest = skipRequest
        _phase = phase
        _isWelcomePlaying = isWelcomePlaying
        self.onCompletion = onCompletion
        let opensOnMark = intro.opening == .mark
        _stage = State(initialValue: opensOnMark ? .settled(at: .logo) : OpeningStageProperties())
        _isMarkShown = State(initialValue: !opensOnMark)
    }

    var body: some View {
        let presentation = LaunchWorkspacePresentation(
            phase: phase,
            reducesMotion: accessibilityReduceMotion,
            reducesTransparency: accessibilityReduceTransparency
        )

        ZStack {
            if !accessibilityReduceMotion, phase != .complete {
                coverAndGlass(presentation)
                OpeningStage(
                    properties: stage,
                    canvasSize: canvasSize,
                    mark: intro.mark,
                    tint: intro.tint
                )
                .opacity(isPresentingWelcome || !isMarkShown ? 0 : 1)
                .scaleEffect(isMarkShown ? 1 : 0.86)
            }
            if isPresentingWelcome {
                WelcomeView(
                    content: WelcomeContent(intro),
                    canvasSize: canvasSize,
                    reducesMotion: accessibilityReduceMotion,
                    reducesTransparency: accessibilityReduceTransparency,
                    onFinish: { finishWelcome(.finished) }
                )
            }
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
        .task(id: sequenceGeneration) {
            guard !hasCompleted else {
                return
            }
            await runSequence()
        }
        .onChange(of: skipRequest) {
            skipSequence()
        }
        .onDisappear {
            finishWelcome(.interrupted)
        }
    }

    @ViewBuilder
    private func coverAndGlass(_ presentation: LaunchWorkspacePresentation) -> some View {
        if !presentation.isWorkspaceAvailable {
            Color.clear
                .contentShape(.rect)
        }

        Rectangle()
            .fill(intro.background)
            .opacity(presentation.workspaceCoverOpacity)
            .animation(.easeInOut(duration: 0.35), value: presentation.workspaceCoverOpacity)
            .allowsHitTesting(false)
            .accessibilityHidden(true)

        LaunchFrostedGlass(isSolid: presentation.restsOnSolidSurface, solid: intro.background)
            .opacity(presentation.frostedGlassOpacity)
            .animation(.smooth(duration: 0.50), value: presentation.frostedGlassOpacity)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func runSequence() async {
        switch mode {
        case .immediate:
            phase = .complete
            await Task.yield()
            completeSequence(reporting: nil)
        case .full:
            if accessibilityReduceMotion {
                await runReducedMotionSequence()
            } else {
                await runFullSequence()
            }
        }
    }

    private func runFullSequence() async {
        do {
            switch intro.opening {
            case .stage:
                _ = advance(to: .construction)
                for step in OpeningTimeline.construction {
                    try await animateStage(after: step.delay, step.animation, step.change)
                }
                _ = advance(to: .logo)
                intro.onEvent?(.markAppeared(duration: 0))
            case .mark:
                try await openOnMark()
            }

            try await Task.sleep(for: .milliseconds(900))
            try Task.checkCancellation()
            await presentWelcomeIfNeeded()
            try Task.checkCancellation()
            _ = advance(to: .settling)

            try await Task.sleep(for: .milliseconds(220))
            try Task.checkCancellation()
            _ = advance(to: .handoffApproach)
            await animateStageUntilSettled(.timingCurve(0.3, 0, 0.15, 1, duration: 0.62), lasting: 0.62) {
                $0.dissolvesMark = true
            }
            try Task.checkCancellation()

            _ = advance(to: .handoff)
            try await Task.sleep(for: .milliseconds(120))
            try Task.checkCancellation()

            settleAtCompletePhase()
            completeSequence(reporting: .finished)
        } catch {
            return
        }
    }

    private func openOnMark() async throws {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            _ = advance(to: .logo)
        }
        try await Task.sleep(for: .milliseconds(150))
        try Task.checkCancellation()
        withAnimation(.smooth(duration: 0.55)) {
            isMarkShown = true
        }
        intro.onEvent?(.markAppeared(duration: 0.55))
        try await Task.sleep(for: .milliseconds(450))
        try Task.checkCancellation()
    }

    private func animateStage(
        after delay: Double,
        _ animation: Animation,
        _ change: (inout OpeningStageProperties) -> Void
    ) async throws {
        try await Task.sleep(for: .seconds(delay))
        try Task.checkCancellation()
        withAnimation(animation) {
            change(&stage)
        }
    }

    private func animateStageUntilSettled(
        _ animation: Animation,
        lasting duration: Double,
        _ change: (inout OpeningStageProperties) -> Void
    ) async {
        let resumption = Resumption()
        await withCheckedContinuation { continuation in
            resumption.continuation = continuation
            withAnimation(animation, completionCriteria: .logicallyComplete) {
                change(&stage)
            } completion: {
                resumption.resume()
            }
            Task {
                try? await Task.sleep(for: .seconds(duration + 0.5))
                resumption.resume()
            }
        }
    }

    private func runReducedMotionSequence() async {
        await presentWelcomeIfNeeded()
        guard !Task.isCancelled else {
            return
        }
        withAnimation(.easeOut(duration: 0.14)) {
            _ = advance(to: .handoff)
        }
        do {
            try await Task.sleep(for: .milliseconds(140))
            try Task.checkCancellation()
        } catch {
            return
        }
        settleAtCompletePhase()
        completeSequence(reporting: .finished)
    }

    private func presentWelcomeIfNeeded() async {
        guard presentsWelcome, !Task.isCancelled else {
            return
        }
        await withCheckedContinuation { continuation in
            welcomeContinuation = continuation
            isPresentingWelcome = true
            isWelcomePlaying = true
        }
    }

    private func finishWelcome(_ outcome: WelcomeOutcome) {
        guard isPresentingWelcome else {
            return
        }
        intro.record(outcome)
        isPresentingWelcome = false
        isWelcomePlaying = false
        welcomeContinuation?.resume()
        welcomeContinuation = nil
    }

    private func skipSequence() {
        guard !hasCompleted else {
            return
        }
        finishWelcome(.skipped)
        sequenceGeneration &+= 1
        settleAtCompletePhase()
        completeSequence(reporting: .skipped)
    }

    private func advance(to nextPhase: LaunchPresentationPhase) -> Bool {
        guard phase.rawValue < nextPhase.rawValue else {
            return false
        }
        phase = nextPhase
        return true
    }

    private func settleAtCompletePhase() {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            phase = .complete
            stage = .settled(at: .complete)
        }
    }

    private func completeSequence(reporting ending: GlassIntroEnding?) {
        guard !hasCompleted else {
            return
        }
        hasCompleted = true
        if let ending {
            intro.onEvent?(.ended(ending))
        }
        onCompletion()
    }
}

#if os(macOS)
private struct LaunchBehindWindowGlass: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .underWindowBackground
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
#endif

private struct LaunchFrostedGlass: View {
    let isSolid: Bool
    let solid: Color

    var body: some View {
        if isSolid {
            Rectangle()
                .fill(solid)
        } else {
            #if os(macOS)
            LaunchBehindWindowGlass()
            #else
            Rectangle()
                .fill(.regularMaterial)
            #endif
        }
    }
}

@MainActor
private final class Resumption {
    var continuation: CheckedContinuation<Void, Never>?

    func resume() {
        continuation?.resume()
        continuation = nil
    }
}
