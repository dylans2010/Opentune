//===--- EventTests.swift - GlassIntroKit -----------------------------------===//
//
// This file is not part of the upstream GlassIntroKit project. It was added
// to OpenTune's vendored copy of GlassIntroKit 0.2.0 and is licensed under
// the Apache License, Version 2.0, like the rest of the package.
//
// See LICENSE for license information
//
//===----------------------------------------------------------------------===//

#if canImport(AppKit)
import AppKit
import SwiftUI
import Testing
@testable import GlassIntroKit

/// The intro played for real in a window, with what it reports recorded
/// against the clock.
@Suite(.serialized)
struct EventTests {
    private final class Recorder {
        var events: [(time: Double, event: GlassIntroEvent)] = []
        let start = Date.now

        func record(_ event: GlassIntroEvent) {
            events.append((Date.now.timeIntervalSince(start), event))
        }
    }

    private struct Host: View {
        let intro: GlassIntro
        @State var isPresented = true

        var body: some View {
            Color.gray
                .glassIntro(intro, isPresented: $isPresented)
        }
    }

    private func makeIntro(_ recorder: Recorder) -> GlassIntro {
        var intro = GlassIntro(
            appName: "Orbit",
            mark: .symbol("globe.americas.fill", color: .blue),
            pages: [.greeting("Welcome", message: "Hello."), .icon("Ready", message: "Go.", symbol: "checkmark")],
            storage: GlassIntroStorage(defaults: UserDefaults(suiteName: "EventTests-\(UUID().uuidString)")!, key: "seen")
        )
        intro.onEvent = recorder.record
        return intro
    }

    private func show(_ intro: GlassIntro) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Host(intro: intro))
        window.orderFrontRegardless()
        return window
    }

    @Test func reportsTheOpeningOnItsOwnTimeline() async throws {
        let recorder = Recorder()
        let window = show(makeIntro(recorder))
        defer { window.close() }
        // The rest of the suite keeps the main actor busy, so this waits for
        // the events rather than for a length of time.
        for _ in 0..<1200 where recorder.events.count < 4 {
            try await Task.sleep(for: .milliseconds(100))
        }
        try await Task.sleep(for: .milliseconds(300))

        let events = recorder.events
        try #require(events.count >= 4)
        #expect(events[0].event == .began(GlassIntroBeginning(presentsWelcome: true, reducesMotion: false)))
        #expect(events[1].event == .markAppeared(duration: 0.55))
        // The mark comes up 0.15 s in, and the welcome follows its 1.35 s on
        // the frosted glass: never sooner, however busy the machine.
        #expect(events[1].time - events[0].time > 0.14)
        guard case .pageTurned(let turn) = events[2].event else {
            Issue.record("expected the first page, got \(events[2].event)")
            return
        }
        #expect(events[2].time - events[0].time > 1.45)
        #expect(turn.index == 0 && turn.isFirstPage && !turn.isLastPage)
        #expect(turn.pageCount == 3)
        // The greeting carries straight on from the mark: it rests, gathers
        // into the pen's point, and is written.
        let canvas = IntroCanvas(size: CGSize(width: 800, height: 600), bodyDiameterRatio: 1)
        let plan = GreetingPlan(canvas: canvas, start: .launch)
        #expect(turn.pictureStart == 0)
        #expect(abs(turn.textTime - plan.textTime) < 1e-9)
        #expect(abs(turn.settleTime - plan.end) < 1e-9)
        let writing = try #require(turn.writing)
        #expect(writing.gatherStart == GreetingPlan.launchRest)
        #expect(abs(writing.start - plan.writingStart) < 1e-9)
        #expect(abs(writing.end - writing.start - GreetingPlan.writingDuration) < 1e-9)
        #expect(writing.start < turn.textTime && turn.textTime < writing.end)
        #expect(events[3].event == .lightRising(start: max(turn.textTime - 2.8, 0.6), duration: 3.0))
        #expect(events.count == 4)
    }

    @Test func reportsAnInterruptionWhenItsWindowGoesAway() async throws {
        let recorder = Recorder()
        let window = show(makeIntro(recorder))
        try await Task.sleep(for: .milliseconds(600))
        window.contentView = nil
        window.close()
        try await Task.sleep(for: .milliseconds(300))
        #expect(recorder.events.last?.event == .ended(.interrupted))
        #expect(recorder.events.filter { $0.event == .ended(.interrupted) }.count == 1)
    }
}
#endif
