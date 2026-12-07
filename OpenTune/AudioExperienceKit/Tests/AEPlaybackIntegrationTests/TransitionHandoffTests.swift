import XCTest
import Foundation
import AEFoundation
import AEOptimization
@testable import AEPlayback

/// The host must actually execute the handoff: pre-rendered overlap, deck swap, exact boundary.
final class TransitionHandoffTests: XCTestCase {
    private let sampleRate = 48_000.0

    private func constant(_ value: Int32, seconds: Double, id: String) -> AELoadedAudio {
        let frames = Int(seconds * sampleRate)
        let format = AEAudioFormat(sampleRate: sampleRate, sampleFormat: .int16, channelLayout: .stereo, codec: "LPCM")
        let channel = [Int32](repeating: value, count: frames)
        let provenance = AESourceProvenance(
            sourceContainer: "wav",
            sourceCodec: "LPCM",
            sampleRate: sampleRate,
            bitDepth: 16,
            channelCount: 2,
            sourceDigest: "digest-\(id)"
        )
        return AELoadedAudio(
            pcm: AEIntegerPCM(format: format, channels: [channel, channel]),
            provenance: provenance,
            track: AETrackDescriptor(id: id, title: id, provenance: provenance)
        )
    }

    private func plan() -> AETransitionPlan {
        AETransitionPlan(
            outgoingTrackID: "outgoing",
            incomingTrackID: "incoming",
            choreography: .equalPowerCrossfade,
            compatibility: AECompatibilityVector(
                total: 0.8, tempo: 0.8, harmonic: 0.8, vocalOverlap: 0.2, phrase: 0.8, energy: 0.8,
                tempoRatio: 1, isTempoCompatible: true, camelotDistance: 0, isHarmonicallyCompatible: true
            ),
            outgoingCueSeconds: 0.5,
            incomingCueSeconds: 0,
            crossfadeSeconds: 0.25
        )
    }

    func testCrossfadeSwapsDecksAtTheExactBoundary() async throws {
        let host = AEUnifiedPlaybackHost(sampleRate: sampleRate)
        let outgoing = constant(10_000, seconds: 1.5, id: "outgoing")
        let incoming = constant(2_000, seconds: 1.5, id: "incoming")
        await host.load(outgoing)
        try await host.preloadNext(incoming)
        try await host.scheduleTransition(plan(), to: incoming.track)
        try await host.play()

        var rendered: [Int32] = []
        for _ in 0..<200 {
            let block = try await host.renderBlock(frames: 512)
            guard let channel = block.channels.first, !channel.isEmpty else { break }
            rendered.append(contentsOf: channel)
        }

        let cue = Int(0.5 * sampleRate)
        let fade = Int(0.25 * sampleRate)
        XCTAssertGreaterThan(rendered.count, cue + fade + 1_000)
        XCTAssertEqual(rendered[0], 10_000)
        XCTAssertEqual(rendered[cue - 1], 10_000, "The outgoing deck must not fade before its cue")
        XCTAssertEqual(rendered[cue], 10_000, accuracy: 2, "The first crossfade sample is still the outgoing deck")
        let midpoint = rendered[cue + fade / 2]
        XCTAssertGreaterThan(midpoint, 2_000)
        XCTAssertLessThan(midpoint, 10_000)
        XCTAssertEqual(rendered[cue + fade + 512], 2_000, accuracy: 2, "After the overlap the next deck is live")
        XCTAssertEqual(rendered[cue + fade], 2_000, accuracy: 2, "The next deck starts at the end of the overlap with no skipped frame")
    }

    func testScheduleWithoutNextAudioWaitsForThePreload() async throws {
        let host = AEUnifiedPlaybackHost(sampleRate: sampleRate)
        let outgoing = constant(8_000, seconds: 1, id: "outgoing")
        let incoming = constant(4_000, seconds: 1, id: "incoming")
        await host.load(outgoing)
        try await host.scheduleTransition(plan(), to: incoming.track)
        var block = try await host.renderBlock(frames: 1_024)
        XCTAssertEqual(block.channels[0].first, 8_000, "No handoff before the next deck exists")
        try await host.preloadNext(incoming)
        let ready = await host.scheduledTransition
        XCTAssertNotNil(ready)
    }
}
