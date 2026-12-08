// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import SwiftUI

extension View {
    public func glassIntro(
        appName: String,
        mark: GlassIntroMark = .standard,
        pages: [GlassIntroPage],
        finale: [String]? = nil
    ) -> some View {
        glassIntro(GlassIntro(appName: appName, mark: mark, pages: pages, finale: finale))
    }

    public func glassIntro(_ intro: GlassIntro) -> some View {
        modifier(GlassIntroModifier(intro: intro, isPresented: nil))
    }

    public func glassIntro(_ intro: GlassIntro, isPresented: Binding<Bool>) -> some View {
        modifier(GlassIntroModifier(intro: intro, isPresented: isPresented))
    }
}

private struct GlassIntroRun {
    let id: Int
    let mode: LaunchSequenceMode
    let presentsWelcome: Bool
}

private struct GlassIntroModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @Environment(\.accessibilityReduceTransparency) private var accessibilityReduceTransparency

    let intro: GlassIntro
    let isPresented: Binding<Bool>?

    @State private var run: GlassIntroRun?
    @State private var phase = LaunchPresentationPhase.complete
    @State private var runCount = 0
    @State private var skipRequest = 0
    @State private var isWelcomePlaying = false

    func body(content: Content) -> some View {
        let presentation = LaunchWorkspacePresentation(
            phase: phase,
            reducesMotion: accessibilityReduceMotion,
            reducesTransparency: accessibilityReduceTransparency
        )
        let isRunning = run != nil

        workspace(content, presentation: presentation, isRunning: isRunning)
            .overlay {
                if let run {
                    GeometryReader { proxy in
                        LaunchSequenceView(
                            intro: intro,
                            mode: run.mode,
                            canvasSize: proxy.size,
                            presentsWelcome: run.presentsWelcome,
                            skipRequest: skipRequest,
                            phase: $phase,
                            isWelcomePlaying: $isWelcomePlaying,
                            onCompletion: complete
                        )
                        .id(run.id)
                    }
                    .ignoresSafeArea()
                    .accessibilityAction(.escape) {
                        skipRequest &+= 1
                    }
                }
            }
            .overlay(alignment: .topTrailing) {
                if isRunning, isWelcomePlaying, intro.showsSkipButton {
                    IntroSkipButton(label: intro.skipButton) {
                        skipRequest &+= 1
                    }
                    .padding(16)
                    .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.3), value: isWelcomePlaying)
            .background {
                if isRunning {
                    Rectangle()
                        .fill(intro.background)
                        .ignoresSafeArea()
                }
            }
            .glassIntroWindowChromeHidden(isRunning && presentation.hidesWindowChrome)
            .glassIntroExitCommand(isRunning ? { skipRequest &+= 1 } : nil)
            .onAppear {
                guard isPresented == nil, runCount == 0 else {
                    return
                }
                startAutomaticRun()
            }
            .onChange(of: isPresented?.wrappedValue ?? false, initial: true) { _, shows in
                guard shows, run == nil else {
                    return
                }
                start(mode: .full, presentsWelcome: intro.welcome != .never && !intro.pages.isEmpty)
            }
            .onDisappear(perform: abandon)
    }

    private func workspace(
        _ content: Content,
        presentation: LaunchWorkspacePresentation,
        isRunning: Bool
    ) -> some View {
        content
            .opacity(isRunning ? presentation.workspaceOpacity : 1)
            .blur(radius: isRunning ? presentation.workspaceBlurRadius : 0)
            .animation(accessibilityReduceMotion ? .easeOut(duration: 0.14) : .smooth(duration: 0.55), value: phase)
            .accessibilityHidden(isRunning && !accessibilityReduceMotion && !presentation.isWorkspaceAvailable)
    }

    private func startAutomaticRun() {
        let presentsWelcome = intro.isWelcomePending
        let mode = LaunchProcessState.shared.claimSequence(
            isAnimationEnabled: intro.playsLaunchAnimation || presentsWelcome
        )
        guard mode == .full else {
            runCount += 1
            return
        }
        start(mode: mode, presentsWelcome: presentsWelcome)
    }

    private func start(mode: LaunchSequenceMode, presentsWelcome: Bool) {
        runCount += 1
        var transaction = Transaction()
        transaction.disablesAnimations = true
        let opensOnMark = mode == .full && intro.opening == .mark && !accessibilityReduceMotion
        withTransaction(transaction) {
            phase = opensOnMark ? .logo : .background
            run = GlassIntroRun(id: runCount, mode: mode, presentsWelcome: presentsWelcome)
        }
        if mode == .full {
            intro.onEvent?(.began(GlassIntroBeginning(
                presentsWelcome: presentsWelcome,
                reducesMotion: accessibilityReduceMotion
            )))
        }
    }

    private func abandon() {
        guard let run else {
            return
        }
        if isPresented == nil, run.mode == .full {
            LaunchProcessState.shared.abandonSequence()
        }
        self.run = nil
        phase = .complete
        isWelcomePlaying = false
        isPresented?.wrappedValue = false
        if run.mode == .full {
            intro.onEvent?(.ended(.interrupted))
        }
    }

    private func complete() {
        if isPresented == nil {
            LaunchProcessState.shared.completeSequence()
        }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            phase = .complete
            run = nil
            isWelcomePlaying = false
        }
        isPresented?.wrappedValue = false
    }
}

private extension View {
    @ViewBuilder
    func glassIntroWindowChromeHidden(_ isHidden: Bool) -> some View {
        #if os(macOS)
        toolbar(removing: isHidden ? .title : nil)
            .toolbar(isHidden ? .hidden : .automatic, for: .windowToolbar)
        #else
        self
        #endif
    }

    @ViewBuilder
    func glassIntroExitCommand(_ action: (() -> Void)?) -> some View {
        #if os(macOS)
        onExitCommand(perform: action)
        #else
        self
        #endif
    }
}
