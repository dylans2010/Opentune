// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import SwiftUI

nonisolated struct WelcomePlayer: Sendable {
    struct Segment: Sendable {
        let motion: any IntroMotion
        let start: Double
        let entry: IntroEntry
        var exit: (from: Double, duration: Double, dissolves: Bool)?
    }

    struct Turn: Equatable, Sendable {
        let textTime: Double
        let settleTime: Double
    }

    typealias Builder = @Sendable (IntroEntry) -> any IntroMotion

    static let longestWait = 1.5
    static let dissolveDuration = 0.6

    private(set) var segments: [Segment]

    init(resting motion: any IntroMotion) {
        segments = [Segment(motion: motion, start: -motion.settleTime, entry: .seed)]
    }

    var current: Segment {
        segments[segments.count - 1]
    }

    @discardableResult
    mutating func turn(
        at clock: Double,
        interaction: IntroInteraction,
        continues: (IntroHandoff) -> Bool,
        arrivesEmpty: Bool = false,
        build: Builder
    ) -> Turn {
        let last = segments.count - 1
        let outgoing = segments[last]
        let settle = outgoing.motion.settleTime
        let turnTime = max(clock, outgoing.start)
        var restTime = outgoing.start + settle
        if case .seed = outgoing.entry, !outgoing.motion.absorbsSeed {
            restTime = max(restTime, outgoing.start + IntroFrame.seedDecayDuration)
        }
        let restHandoff = outgoing.motion.handoff(
            at: max(turnTime - outgoing.start, settle),
            interaction: interaction
        )
        let carriesOn = continues(restHandoff)
            && (interaction.reducesMotion || restTime - turnTime <= Self.longestWait)
        let entry: IntroEntry = carriesOn ? .handoff(restHandoff) : arrivesEmpty ? .empty : .seed
        let motion = build(entry)

        if interaction.reducesMotion {
            segments = [Segment(motion: motion, start: clock - motion.settleTime, entry: entry)]
            return Turn(textTime: clock, settleTime: clock)
        }

        if carriesOn {
            segments.append(Segment(motion: motion, start: max(turnTime, restTime), entry: entry))
        } else {
            let duration = arrivesEmpty ? Self.dissolveDuration : outgoing.motion.exitDuration
            segments[last].exit = (turnTime, duration, arrivesEmpty)
            segments.append(Segment(motion: motion, start: turnTime + duration, entry: entry))
        }
        trim(before: clock)
        return Turn(
            textTime: current.start + current.motion.textTime,
            settleTime: current.start + current.motion.settleTime
        )
    }

    func frame(at clock: Double, interaction: IntroInteraction) -> IntroFrame {
        let segment = segments[index(at: clock)]
        let time = max(clock - segment.start, 0)
        var frame = segment.motion.frame(at: time, interaction: interaction)
        if case .seed = segment.entry, !segment.motion.absorbsSeed, !interaction.reducesMotion {
            frame = frame.withDecayingSeed(segment.motion.context.canvas.seed, elapsed: time)
        }
        if let exit = segment.exit, clock >= exit.from {
            let progress = exit.duration > 0 ? (clock - exit.from) / exit.duration : 1
            return exit.dissolves
                ? frame.dissolved(progress: progress)
                : segment.motion.exitFrame(from: frame, at: time, progress: progress)
        }
        return frame
    }

    func isMoving(at clock: Double, interaction: IntroInteraction) -> Bool {
        guard !interaction.reducesMotion else {
            return false
        }
        return clock < current.start + current.motion.settleTime || current.motion.isLive
    }

    func isInteractive(at clock: Double) -> Bool {
        clock >= current.start && current.motion.isInteractive
    }

    mutating func rebuildAtRest(at clock: Double, motion: any IntroMotion, entry: IntroEntry) {
        segments = [Segment(motion: motion, start: clock - motion.settleTime, entry: entry)]
    }

    func canvas(at clock: Double) -> IntroCanvas {
        segments[index(at: clock)].motion.context.canvas
    }

    func isAtRest(at clock: Double) -> Bool {
        clock >= current.start + current.motion.settleTime
    }

    private func index(at clock: Double) -> Int {
        segments.lastIndex { $0.start <= clock } ?? 0
    }

    private mutating func trim(before clock: Double) {
        let first = index(at: clock)
        if first > 0 {
            segments.removeFirst(first)
        }
    }
}

nonisolated struct SeedMotion: IntroMotion {
    let context: IntroContext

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
        .seed(context.canvas.seed)
    }
}
