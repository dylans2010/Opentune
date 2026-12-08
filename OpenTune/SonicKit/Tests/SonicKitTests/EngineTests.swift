import Accelerate
import Testing
@testable import SonicKit

private let sampleRate = 48_000.0

private func tone(seconds: Double, amplitude: Float = 0.5, frequency: Float = 440) -> SonicPCMStorage {
    let frames = Int(seconds * sampleRate)
    var buffer = SonicBuffer(
        mono: OscillatorEngine(sampleRate: sampleRate).render(.sine, frequency: frequency, frameCount: frames),
        sampleRate: sampleRate
    )
    buffer.apply(gain: amplitude)
    buffer.apply(envelope: EnvelopeGenerator.fades(frameCount: frames, fadeIn: 96, fadeOut: 96))
    return SonicPCMStorage(buffer)
}

private func firstAudibleFrame(_ signal: [Float]) -> Int? {
    signal.firstIndex { abs($0) > 1e-4 }
}

@Suite struct RenderCoreTests {
    private let core = SonicRenderCore(sampleRate: sampleRate, secondsPerHostTick: 1e-9, usesHostTime: true)

    private func render(hostTime: UInt64, frames: Int) -> (left: [Float], right: [Float], silent: Bool) {
        var left = [Float](repeating: 9, count: frames)
        var right = [Float](repeating: 9, count: frames)
        let silent = left.withUnsafeMutableBufferPointer { left in
            right.withUnsafeMutableBufferPointer { right in
                core.render(hostTime: hostTime, hostTimeValid: true, frameCount: frames, left: left.baseAddress!, right: right.baseAddress!)
            }
        }
        return (left, right, silent)
    }

    @Test func startsOnTheExactSampleOfItsHostTime() {
        let storage = tone(seconds: 0.1)
        let now: UInt64 = 5_000_000_000
        // 10 ms ahead is 480 frames at 48 kHz.
        #expect(core.arm(storage, startHostTime: now + 10_000_000, delayFrames: 0, gain: 1, generation: 1) != nil)
        let output = render(hostTime: now, frames: 1024)
        #expect(!output.silent)
        #expect(output.left[0..<480].allSatisfy { $0 == 0 })
        #expect(Array(output.left[480..<1024]) == Array(storage.buffer.left[0..<544]))
        // The next buffer carries straight on.
        let next = render(hostTime: now + 21_333_333, frames: 1024)
        #expect(Array(next.left[0..<1024]) == Array(storage.buffer.left[544..<1568]))
    }

    @Test func waitsForAStartThatIsBuffersAway() {
        let storage = tone(seconds: 0.05)
        _ = core.arm(storage, startHostTime: 2_000_000_000, delayFrames: 0, gain: 1, generation: 1)
        #expect(render(hostTime: 1_000_000_000, frames: 512).silent)
        #expect(core.activeCount == 1)
        #expect(!render(hostTime: 2_000_000_000, frames: 512).silent)
    }

    @Test func joinsALateSoundInStepAndWithoutAClick() {
        let storage = tone(seconds: 1)
        let now: UInt64 = 5_000_000_000
        // Should have started 0.5 s ago: it joins 24,000 frames in.
        _ = core.arm(storage, startHostTime: now - 500_000_000, delayFrames: 0, gain: 1, generation: 1)
        let output = render(hostTime: now, frames: 1024)
        #expect(output.left[0] == 0)
        let source = storage.buffer.left
        #expect(abs(output.left[1000] - source[25_000]) < 1e-5)
        let steps = zip(output.left.dropFirst(), output.left).map { abs($0 - $1) }
        #expect(steps.max()! < 0.05)
    }

    @Test func dropsASoundThatIsAlreadyOver() {
        _ = core.arm(tone(seconds: 0.1), startHostTime: 1_000_000_000, delayFrames: 0, gain: 1, generation: 1)
        #expect(render(hostTime: 9_000_000_000, frames: 512).silent)
        var reclaimed = 0
        core.reclaim { _ in reclaimed += 1 }
        #expect(reclaimed == 1)
        #expect(core.activeCount == 0)
    }

    @Test func fadesOutOnlyTheGenerationAskedFor() {
        let old = tone(seconds: 1, amplitude: 0.4)
        let new = tone(seconds: 1, amplitude: 0.4, frequency: 660)
        let now: UInt64 = 1_000_000_000
        _ = core.arm(old, startHostTime: now, delayFrames: 0, gain: 1, generation: 1)
        _ = render(hostTime: now, frames: 960)
        core.fadeFrames.store(480, ordering: .relaxed)
        core.fadeGeneration.store(1, ordering: .relaxed)
        _ = core.arm(new, startHostTime: now + 20_000_000, delayFrames: 0, gain: 1, generation: 2)
        let output = render(hostTime: now + 20_000_000, frames: 960)
        // Past the fade, only the new sound is left, untouched.
        #expect(Array(output.left[600..<960]) == Array(new.buffer.left[600..<960]))
        let steps = zip(output.left.dropFirst(), output.left).map { abs($0 - $1) }
        #expect(steps.max()! < 0.06)
        #expect(core.activeCount == 1)
    }

    @Test func overlappingVoicesNeverClip() {
        let now: UInt64 = 1_000_000_000
        for _ in 0..<6 {
            _ = core.arm(tone(seconds: 0.2, amplitude: 0.7), startHostTime: now, delayFrames: 0, gain: 1, generation: 1)
        }
        let output = render(hostTime: now, frames: 4096)
        #expect(vDSP.maximumMagnitude(output.left) <= DynamicsProcessor.clipCeiling)
        #expect(vDSP.maximumMagnitude(output.left) > DynamicsProcessor.clipKnee)
        #expect(vDSP.sumOfSquares(output.left).isFinite)
    }

    @Test func refusesMoreVoicesThanItHasSlotsAndReusesFreedOnes() {
        let storage = tone(seconds: 0.01)
        for _ in 0..<SonicRenderCore.capacity {
            #expect(core.arm(storage, startHostTime: 1, delayFrames: 0, gain: 1, generation: 1) != nil)
        }
        #expect(core.arm(storage, startHostTime: 1, delayFrames: 0, gain: 1, generation: 1) == nil)
        _ = render(hostTime: 1, frames: 1024)
        core.reclaim { _ in }
        #expect(core.arm(storage, startHostTime: 1, delayFrames: 0, gain: 1, generation: 1) != nil)
    }
}

@MainActor
@Suite struct EngineTests {
    private let synchronizer = AnimationSynchronizer()

    @Test func playsThroughTheEngineAtTheScheduledTime() throws {
        let engine = SonicEngine(sampleRate: sampleRate, manualRendering: true)
        let storage = tone(seconds: 0.1)
        let start = synchronizer.now().hostTime + synchronizer.ticks(0.25)
        #expect(engine.schedule(storage, atHostTime: start, gain: 0.5))
        let output = try engine.renderOffline(frameCount: 24_000)
        let first = try #require(firstAudibleFrame(output.left))
        // 0.25 s is 12,000 frames; scheduling itself takes a few samples' time.
        #expect(abs(first - 12_000) < 200)
        #expect(abs(output.peak - 0.25) < 0.01)
        #expect(output.left == output.right)
        #expect(output.left[20_000...].allSatisfy { $0 == 0 })
        #expect(!engine.hasActiveVoices)
        engine.shutdown()
        #expect(!engine.isRunning)
    }

    @Test func fadeOutEndsInSilenceWithoutAStep() throws {
        let engine = SonicEngine(sampleRate: sampleRate, manualRendering: true)
        engine.schedule(tone(seconds: 2), atHostTime: 0)
        _ = try engine.renderOffline(frameCount: 4800)
        engine.fadeOut(over: 0.05)
        let output = try engine.renderOffline(frameCount: 9600)
        let steps = zip(output.left.dropFirst(), output.left).map { abs($0 - $1) }
        #expect(steps.max()! < 0.05)
        #expect(output.left[4096...].allSatisfy { $0 == 0 })
        #expect(!engine.hasActiveVoices)
        // What is scheduled after a fade plays in full.
        engine.schedule(tone(seconds: 0.05), atHostTime: 0)
        #expect(try engine.renderOffline(frameCount: 2400).peak > 0.45)
        engine.shutdown()
    }

    @Test func stopDropsEveryVoice() throws {
        let engine = SonicEngine(sampleRate: sampleRate, manualRendering: true)
        engine.schedule(tone(seconds: 2), atHostTime: 0)
        _ = try engine.renderOffline(frameCount: 1024)
        #expect(engine.hasActiveVoices)
        engine.stop()
        #expect(!engine.hasActiveVoices)
        #expect(try engine.renderOffline(frameCount: 1024).peak == 0)
        engine.shutdown()
    }

    /// Through the real output, silently: the render thread must see the voice
    /// start on the host clock and play it to its end.
    @Test func realOutputPlaysAVoiceOnTheHostClock() async throws {
        let engine = SonicEngine(sampleRate: sampleRate)
        do {
            try engine.start()
        } catch {
            // No output device on this machine.
            return
        }
        let scheduled = synchronizer.now().hostTime
        engine.schedule(tone(seconds: 0.1), atHostTime: scheduled + synchronizer.ticks(0.2), gain: 0)
        for _ in 0..<1000 where engine.hasActiveVoices {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(!engine.hasActiveVoices)
        // Played to its end no sooner than its start time plus its length:
        // it waited for its moment rather than starting at once.
        #expect(synchronizer.seconds(from: scheduled, to: synchronizer.now().hostTime) > 0.28)
        engine.shutdown()
        #expect(!engine.isRunning)
    }

    @Test func refusesAudioAtAnotherSampleRate() {
        let engine = SonicEngine(sampleRate: 44_100, manualRendering: true)
        #expect(!engine.schedule(tone(seconds: 0.1), atHostTime: 0))
        #expect(!engine.schedule(SonicPCMStorage(SonicBuffer(frameCount: 0, sampleRate: 44_100)), atHostTime: 0))
    }
}
