// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import SwiftUI

struct WelcomeView: View {
    let content: WelcomeContent
    let canvasSize: CGSize
    let reducesMotion: Bool
    var reducesTransparency = false
    let onFinish: @MainActor () -> Void

    @State var player: WelcomePlayer?
    @State var clockOrigin = Date.now
    @State var revealedPage: Int?
    @State var isBusy = true
    @State var isMoving = true
    @State var isInteractive = false
    @State var backdropPage = 0
    @State var blackOpacity = 0.0
    @State var pictureOpacity = 0.0
    @State var pictureScale: CGFloat = 1.08
    @State var pictureBlur: CGFloat = 24
    @State var outlines: [String: Path] = [:]
    @State var textTops: [Int: CGFloat] = [:]
    @State var stageBottom: CGFloat?
    @State var yawOffset = 0.0
    @State var yawAtDragStart = 0.0
    @State var isFinishing = false
    @State var currentPage = -1
    @State var resizeTask: Task<Void, Never>?

    nonisolated static let coordinateSpace = "welcome"

    var body: some View {
        ZStack {
            Color.black
                .opacity(blackOpacity)

            backdrop

            TimelineView(.animation(paused: !isMoving)) { context in
                if let player {
                    let time = clock(at: context.date)
                    let laidOut = player.canvas(at: time).size
                    IntroFrameView(
                        frame: player.frame(at: time, interaction: interaction),
                        canvasSize: laidOut,
                        content: content
                    )
                    .scaleEffect(min(canvasSize.width / laidOut.width, canvasSize.height / laidOut.height))
                    .frame(width: canvasSize.width, height: canvasSize.height)
                }
            }
            .allowsHitTesting(false)

            dragSurface

            ZStack(alignment: .bottom) {
                ForEach(content.pages.indices, id: \.self) { index in
                    WelcomePageText(
                        page: content.pages[index],
                        index: index,
                        pageCount: content.pageCount,
                        continueButton: content.continueButton,
                        isRevealed: revealedPage == index,
                        isEnabled: !isBusy,
                        isCompact: isCompact,
                        onContinue: { advance(from: index) },
                        onTopChange: { textTops[index] = $0 }
                    )
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, isCompact ? 36 : 56)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)

            WelcomeReadyText(
                index: content.readyIndex,
                pageCount: content.pageCount,
                title: content.startTitle,
                button: content.startButton,
                isRevealed: revealedPage == content.readyIndex,
                isEnabled: !isBusy,
                isCompact: isCompact,
                onBegin: beginFinale
            )
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
        .coordinateSpace(.named(Self.coordinateSpace))
        .clipped()
        .task {
            await start()
        }
        .onChange(of: canvasSize) {
            scheduleLayout()
        }
    }

    @ViewBuilder
    private var backdrop: some View {
        let styles = content.backdropStyles
        if reducesTransparency {
            WelcomeBackdrop(styles: styles, page: backdropPage, reducesMotion: reducesMotion, reducesTransparency: true)
                .opacity(pictureOpacity)
        } else {
            blurredBackdrop(styles)
        }
    }

    private func blurredBackdrop(_ styles: [BackdropStyle]) -> some View {
        ZStack {
            WelcomeBackdrop(styles: styles, page: backdropPage, reducesMotion: reducesMotion)
                .scaleEffect(pictureScale)
                .blur(radius: reducesMotion ? 0 : pictureBlur)
            BottomSoftening {
                WelcomeBackdrop(styles: styles, page: backdropPage, reducesMotion: reducesMotion)
                    .scaleEffect(pictureScale)
            }
            .blur(radius: reducesMotion ? 0 : pictureBlur)
        }
        .opacity(pictureOpacity)
    }

    @ViewBuilder
    private var dragSurface: some View {
        #if !os(tvOS)
        if isInteractive, !reducesMotion {
            Color.clear
                .contentShape(.rect)
                .gesture(
                    DragGesture()
                        .onChanged { value in
                            yawOffset = yawAtDragStart + value.translation.width * 0.01
                        }
                        .onEnded { _ in
                            yawAtDragStart = yawOffset
                        }
                )
        }
        #endif
    }

    var isCompact: Bool {
        canvasSize.width < 640
    }

    var interaction: IntroInteraction {
        IntroInteraction(yawOffset: yawOffset, reducesMotion: reducesMotion)
    }

    var canvas: IntroCanvas {
        IntroCanvas(size: canvasSize, bodyDiameterRatio: content.mark.bodyDiameterRatio, stageBottom: stageBottom)
    }

    func clock(at date: Date) -> Double {
        date.timeIntervalSince(clockOrigin)
    }
}

extension WelcomeContent {
    var backdropStyles: [BackdropStyle] {
        pages.map { BackdropStyle($0.background, picture: .page($0.visual)) }
            + [BackdropStyle(.automatic, picture: .rest)]
    }
}
