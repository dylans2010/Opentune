import Foundation
import Testing
@testable import SonicKit

@MainActor
private final class Coordinator: SonicAudioSessionCoordinating {
    var grant = SonicSessionGrant.exclusive
    var begins = 0
    var ends = 0

    func beginSonicPlayback() -> SonicSessionGrant {
        begins += 1
        return grant
    }

    func endSonicPlayback() {
        ends += 1
    }
}

/// A steady tone at 0.5, long enough to still be sounding when measured.
private func tone(seconds: Double) -> SonicAudioCache.Renderer {
    { _, sampleRate in
        var buffer = SonicBuffer(
            mono: OscillatorEngine(sampleRate: sampleRate).render(.sine, frequency: 440, frameCount: Int(seconds * sampleRate)),
            sampleRate: sampleRate
        )
        buffer.apply(gain: 0.5)
        buffer.apply(envelope: EnvelopeGenerator.fades(frameCount: buffer.frameCount, fadeIn: 96, fadeOut: 96))
        return buffer
    }
}

@MainActor
private func makeController(_ coordinator: Coordinator, renderer: @escaping SonicAudioCache.Renderer = tone(seconds: 1)) -> SonicPlaybackController {
    SonicPlaybackController(
        accessibility: SonicAccessibilityManager(defaults: UserDefaults(suiteName: "SonicKitTests-\(UUID().uuidString)")!),
        session: SonicAudioSession(coordinator: coordinator),
        persistentCacheDirectory: nil,
        renderer: renderer,
        makeEngine: { SonicEngine(sampleRate: $0, manualRendering: true) }
    )
}

@MainActor
@Suite struct PlaybackControllerTests {
    private let cue = SonicCue.completionChord
    private let coordinator = Coordinator()

    private func preparedController() async -> SonicPlaybackController {
        let controller = makeController(coordinator)
        controller.prepare([cue])
        await controller.preparation?.value
        return controller
    }

    @Test func playsAPreparedTimelineAtFullLevel() async throws {
        let controller = await preparedController()
        #expect(controller.beginSession())
        controller.play(SonicTimeline([.init(cue)]))
        let engine = try #require(controller.currentEngine)
        let output = try engine.renderOffline(frameCount: 9600)
        #expect(abs(output.peak - 0.5) < 0.01)
        #expect(coordinator.begins == 1)
    }

    @Test func playsNothingOutsideASession() async {
        let controller = await preparedController()
        controller.play(SonicTimeline([.init(cue)]))
        #expect(controller.currentEngine == nil)
        #expect(coordinator.begins == 0)
    }

    @Test func aRefusedSessionStaysSilentAndHoldsNothing() async {
        coordinator.grant = .denied
        let controller = await preparedController()
        #expect(!controller.beginSession())
        controller.play(SonicTimeline([.init(cue)]))
        #expect(controller.currentEngine == nil)
        #expect(!controller.isSessionActive)
    }

    @Test func playsQuietlyUnderTheAppsMusicAndWhenGentle() async throws {
        coordinator.grant = .mixedWithPlayback
        let controller = await preparedController()
        #expect(controller.beginSession(intensity: .gentle))
        controller.play(SonicTimeline([.init(cue, gain: 0.5)]))
        let output = try #require(controller.currentEngine).renderOffline(frameCount: 9600)
        let expected = 0.5 * SonicIntensity.gentle.gain * SonicPlaybackController.mixedGain * 0.5
        #expect(abs(output.peak - expected) < 0.005)
    }

    @Test func restartingNeverLeavesTwoInstancesSounding() async throws {
        let controller = await preparedController()
        controller.beginSession()
        controller.play(SonicTimeline([.init(cue)]))
        let engine = try #require(controller.currentEngine)
        _ = try engine.renderOffline(frameCount: 4800)

        // The experience starts over while the first run is still sounding.
        controller.beginSession()
        controller.play(SonicTimeline([.init(cue)]))
        #expect(controller.currentEngine === engine)
        let overlap = try engine.renderOffline(frameCount: 9600)
        // The first run is gone within its short fade; one voice remains.
        #expect(overlap.left[7200...].map(abs).max()! <= 0.5001)
        #expect(overlap.peak < 0.95)
        var remaining = 0
        while engine.hasActiveVoices, remaining < 200 {
            _ = try engine.renderOffline(frameCount: 4800)
            remaining += 1
        }
        // Exactly one run's worth of sound was left to play out.
        #expect(remaining <= 10)
    }

    @Test func fadingOutReleasesEverything() async throws {
        let controller = await preparedController()
        controller.beginSession()
        controller.play(SonicTimeline([.init(cue)]))
        let engine = try #require(controller.currentEngine)
        controller.endSession(.fadeOut(0.05))
        #expect(!controller.isSessionActive)
        let output = try engine.renderOffline(frameCount: 4800)
        #expect(output.left[4000...].allSatisfy { $0 == 0 })
        // Nothing more can be scheduled once the session has ended.
        controller.play(SonicTimeline([.init(cue)]))
        #expect(!engine.hasActiveVoices)

        try await Task.sleep(for: .milliseconds(400))
        #expect(controller.currentEngine == nil)
        #expect(coordinator.ends == 1)
    }

    @Test func ringingOutReleasesOnceTheSoundHasDecayed() async throws {
        let controller = await preparedController()
        controller.beginSession()
        controller.play(SonicTimeline([.init(cue)]))
        controller.endSession(.ringOut)
        #expect(controller.currentEngine != nil)
        try await Task.sleep(for: .milliseconds(1600))
        #expect(controller.currentEngine == nil)
        #expect(coordinator.ends == 1)
    }

    @Test func aNewSessionKeepsTheEngineFromBeingReleased() async throws {
        let controller = await preparedController()
        controller.beginSession()
        controller.play(SonicTimeline([.init(cue)]))
        controller.endSession(.fadeOut(0.05))
        controller.prepare([cue])
        await controller.preparation?.value
        controller.beginSession()
        controller.play(SonicTimeline([.init(cue)]))
        try await Task.sleep(for: .milliseconds(400))
        #expect(controller.isSessionActive)
        #expect(controller.currentEngine != nil)
        #expect(coordinator.ends == 0)
    }

    @Test func aCueThatIsNotReadyJoinsOnceItIs() async throws {
        // Long enough to still be due however late it is rendered.
        let controller = makeController(coordinator, renderer: tone(seconds: 60))
        controller.beginSession()
        controller.play(SonicTimeline([.init(cue)]))
        // The engine is up from the start of the session; the cue is not.
        let engine = try #require(controller.currentEngine)
        #expect(engine.isRunning)
        #expect(!engine.hasActiveVoices)
        for _ in 0..<1000 where !engine.hasActiveVoices {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(engine.hasActiveVoices)
    }
}

@MainActor
@Suite struct AccessibilityTests {
    @Test func onboardingSoundIsOnUntilTurnedOffAndStaysOff() {
        let name = "SonicKitTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(SonicAccessibilityManager.onboardingSoundPreferenceKey == "com.OpenTune.SonicKit.OnboardingSound.isEnabled")
        #expect(SonicAccessibilityManager(defaults: defaults).isOnboardingSoundEnabled)
        SonicAccessibilityManager(defaults: defaults).isOnboardingSoundEnabled = false
        #expect(!SonicAccessibilityManager(defaults: defaults).isOnboardingSoundEnabled)
        #expect(defaults.bool(forKey: "com.OpenTune.SonicKit.OnboardingSound.isEnabled") == false)
    }

    @Test func reducedMotionAsksForGentleSound() {
        let manager = SonicAccessibilityManager(defaults: UserDefaults(suiteName: "SonicKitTests-\(UUID().uuidString)")!)
        #expect(manager.intensity(animationReducesMotion: true) == .gentle)
        #expect(SonicIntensity.gentle.gain < SonicIntensity.full.gain)
    }
}
