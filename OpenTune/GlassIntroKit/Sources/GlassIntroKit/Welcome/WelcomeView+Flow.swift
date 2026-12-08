// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import SwiftUI

extension WelcomeView {
    func start() async {
        clockOrigin = .now
        player = WelcomePlayer(resting: LaunchMotion(entry: .seed, context: context(for: 0)))
        outlines = await SymbolOutlines.outlines(for: content.tracedSymbols)
        stageBottom = textTops.values.min()
        clockOrigin = .now
        player = WelcomePlayer(resting: LaunchMotion(entry: .seed, context: context(for: 0)))

        withAnimation(.easeInOut(duration: reducesMotion ? 0.35 : 0.6)) {
            blackOpacity = 1
        }
        let turn = turn(to: 0, at: 0)
        report(turn, to: 0, at: 0)
        if reducesMotion {
            content.onEvent?(.lightRising(start: 0, duration: 0.35))
            withAnimation(.easeOut(duration: 0.35)) {
                riseLight()
            }
        } else {
            let rise = max(turn.textTime - 2.8, 0.6)
            content.onEvent?(.lightRising(start: rise, duration: 3.0))
            Task {
                try? await Task.sleep(for: .seconds(rise))
                withAnimation(.easeInOut(duration: 3.0)) {
                    riseLight()
                }
            }
        }
        await settle(on: 0, after: turn)
    }

    func advance(from index: Int) {
        guard !isBusy, revealedPage == index, player != nil else {
            return
        }
        let next = index + 1
        isBusy = true
        revealedPage = nil
        withAnimation(.timingCurve(0.45, 0, 0.25, 1, duration: reducesMotion ? 0.4 : 2.2)) {
            backdropPage = next
        }
        let now = clock(at: .now)
        let turn = turn(to: next, at: now)
        report(turn, to: next, at: now)
        Task {
            await settle(on: next, after: turn)
        }
    }

    func beginFinale() {
        guard !isBusy, !isFinishing, revealedPage == content.readyIndex, var player else {
            return
        }
        isBusy = true
        isFinishing = true
        revealedPage = nil
        let now = clock(at: .now)
        let context = context(for: content.readyIndex)
        let turn = player.turn(
            at: now,
            interaction: interaction,
            continues: IntroPicture.finale.continues(from:),
            build: { entry in IntroPicture.finale.motion(entry: entry, context: context) }
        )
        self.player = player
        isMoving = true
        isInteractive = false
        let blackTime = (player.current.motion as? FinaleMotion)?.blackTime ?? 0
        let finaleStart = player.current.start
        if let finale = player.current.motion as? FinaleMotion {
            let origin = finaleStart - now
            let time = { (moment: Double) in max(origin + moment, 0) }
            content.onEvent?(.finaleBegan(GlassIntroFinale(
                wordStarts: finale.reveal.wordStarts.map(time),
                wordArrival: FinaleReveal.wordArrival,
                blackStart: time(finale.reveal.blackStart),
                markStart: time(finale.reveal.glassMarkStart),
                colourStart: time(finale.reveal.colourStart),
                colourDuration: FinaleReveal.colourDuration,
                end: time(finale.reveal.end),
                reducesMotion: reducesMotion
            )))
        }
        Task {
            try? await Task.sleep(for: .seconds(max(finaleStart + blackTime - now, 0)))
            withAnimation(.easeInOut(duration: reducesMotion ? 0.3 : 0.8)) {
                pictureOpacity = 0
            }
            try? await Task.sleep(for: .seconds(max(turn.settleTime - clock(at: .now), reducesMotion ? 0.6 : 0)))
            withAnimation(.easeInOut(duration: reducesMotion ? 0.2 : 0.5)) {
                blackOpacity = 0
            }
            try? await Task.sleep(for: .milliseconds(reducesMotion ? 220 : 520))
            onFinish()
        }
    }

    @discardableResult
    func turn(to index: Int, at clock: Double) -> WelcomePlayer.Turn {
        layOutAgainIfNeeded()
        guard var player else {
            return WelcomePlayer.Turn(textTime: clock, settleTime: clock)
        }
        currentPage = index
        let picture = content.picture(at: index)
        let context = context(for: index)
        let turn = player.turn(
            at: clock,
            interaction: interaction,
            continues: picture.continues(from:),
            arrivesEmpty: picture.arrivesEmpty,
            build: { entry in picture.motion(entry: entry, context: context) }
        )
        self.player = player
        isMoving = true
        isInteractive = false
        return turn
    }

    func report(_ turn: WelcomePlayer.Turn, to index: Int, at clock: Double) {
        guard let player else {
            return
        }
        let start = player.current.start - clock
        var writing: GlassIntroWriting?
        if !reducesMotion, let plan = (player.current.motion as? GreetingMotion)?.plan {
            writing = GlassIntroWriting(
                gatherStart: max(start + plan.shrinkStart, 0),
                start: max(start + plan.writingStart, 0),
                end: max(start + plan.writingStart + GreetingPlan.writingDuration, 0)
            )
        }
        content.onEvent?(.pageTurned(GlassIntroPageTurn(
            index: index,
            pageCount: content.pageCount,
            pictureStart: max(start, 0),
            textTime: max(turn.textTime - clock, 0),
            settleTime: max(turn.settleTime - clock, 0),
            writing: writing,
            reducesMotion: reducesMotion
        )))
    }

    func settle(on index: Int, after turn: WelcomePlayer.Turn) async {
        let minimum = reducesMotion ? 0.3 : 0.35
        try? await Task.sleep(for: .seconds(max(turn.textTime - clock(at: .now), minimum)))
        guard !isFinishing else {
            return
        }
        revealedPage = index
        isBusy = false
        try? await Task.sleep(for: .seconds(max(turn.settleTime - clock(at: .now), 0) + 0.05))
        layOutAgainIfNeeded()
        updateMotion()
    }

    func updateMotion() {
        guard let player else {
            return
        }
        let now = clock(at: .now)
        isMoving = player.isMoving(at: now, interaction: interaction)
        isInteractive = player.isInteractive(at: now)
    }

    func scheduleLayout() {
        resizeTask?.cancel()
        resizeTask = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let player, player.isAtRest(at: clock(at: .now)) else {
                return
            }
            layOutAgainIfNeeded()
            updateMotion()
        }
    }

    func layOutAgainIfNeeded() {
        guard var player, !isFinishing, currentPage >= 0 else {
            return
        }
        stageBottom = textTops.values.min()
        guard player.current.motion.context.canvas != canvas else {
            return
        }
        let continued: Bool
        if case .handoff = player.current.entry {
            continued = true
        } else {
            continued = false
        }
        let resting = content.restingMotion(
            for: currentPage,
            carriesOn: continued,
            interaction: interaction,
            context: context(for:)
        )
        player.rebuildAtRest(at: clock(at: .now), motion: resting.motion, entry: resting.entry)
        self.player = player
    }

    func context(for index: Int) -> IntroContext {
        content.context(page: index, canvas: canvas, outlines: outlines, textTop: textTops[index])
    }

    private func riseLight() {
        pictureOpacity = 1
        pictureScale = 1
        pictureBlur = 0
    }
}
