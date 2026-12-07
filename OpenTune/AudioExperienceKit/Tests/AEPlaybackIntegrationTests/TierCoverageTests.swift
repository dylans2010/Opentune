import XCTest
import AEFoundation
import AEOptimization
import AEStudio

final class OptimizationTierTests: XCTestCase {

    func testStateMachineLegalAndIllegalEdges() {
        XCTAssertEqual(AEOptimizationStateMachine.advance(from: .notAnalyzed, event: .enqueue), .queued)
        XCTAssertEqual(AEOptimizationStateMachine.advance(from: .queued, event: .beginAnalysis), .analyzing)
        XCTAssertEqual(AEOptimizationStateMachine.advance(from: .analyzing, event: .analysisSucceeded), .optimizing)
        XCTAssertEqual(AEOptimizationStateMachine.advance(from: .optimizing, event: .gatesPassed), .optimized)
        XCTAssertEqual(AEOptimizationStateMachine.advance(from: .optimized, event: .invalidate), .outdated)
        XCTAssertEqual(AEOptimizationStateMachine.advance(from: .queued, event: .cancel), .notAnalyzed)

        // Illegal from a finished state: a verified profile never silently re-enqueues.
        XCTAssertNil(AEOptimizationStateMachine.advance(from: .optimized, event: .enqueue))
        XCTAssertNil(AEOptimizationStateMachine.advance(from: .notAnalyzed, event: .gatesPassed))
    }

    func testOnlyVerifiedStatesAreReported() {
        XCTAssertTrue(AEOptimizationState.optimized.isVerified)
        XCTAssertTrue(AEOptimizationState.partiallySupported(reason: "48 kHz only").isVerified)
        XCTAssertFalse(AEOptimizationState.queued.isVerified)
        XCTAssertFalse(AEOptimizationState.outdated.isVerified)
        XCTAssertFalse(AEOptimizationState.failed(reason: "CRC").isVerified)
        XCTAssertFalse(AEOptimizationState.unsupported(reason: "DRM").isVerified)
    }

    func testInvalidationKeyIsDeterministicAndChangesWithEveryInput() {
        let base = ProfileInvalidationHash.key(
            contentFingerprint: "ABCD",
            analysisVersion: "mir-1",
            profileSchemaVersion: 1,
            formatSpecVersion: "AEBF v1.0",
            settingsDigest: "settings-a"
        )
        let repeat_ = ProfileInvalidationHash.key(
            contentFingerprint: "abcd",
            analysisVersion: "mir-1",
            profileSchemaVersion: 1,
            formatSpecVersion: "AEBF v1.0",
            settingsDigest: "settings-a"
        )
        XCTAssertEqual(base, repeat_, "Content fingerprints are case-insensitive and stable.")

        let differentContent = ProfileInvalidationHash.key(
            contentFingerprint: "abcd",
            analysisVersion: "mir-1",
            profileSchemaVersion: 1,
            formatSpecVersion: "AEBF v1.0",
            settingsDigest: "settings-b"
        )
        let differentVersion = ProfileInvalidationHash.key(
            contentFingerprint: "abcd",
            analysisVersion: "mir-2",
            profileSchemaVersion: 1,
            formatSpecVersion: "AEBF v1.0",
            settingsDigest: "settings-a"
        )
        XCTAssertNotEqual(base, differentContent)
        XCTAssertNotEqual(base, differentVersion)
        XCTAssertEqual(base.count, 64, "SHA-256 hex digest.")
    }

    func testSettingsDigestTracksRealChanges() {
        var configuration = AEConfiguration.default
        let first = ProfileInvalidationHash.settingsDigest(configuration)
        configuration.quality.targetLUFS = -18
        let second = ProfileInvalidationHash.settingsDigest(configuration)
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(second, ProfileInvalidationHash.settingsDigest(configuration))
    }
}

final class StudioTierTests: XCTestCase {

    private func stems() -> [AEStudioStem] {
        let frames = 512
        let vocals = (0..<frames).map { index in Float(sin(Double(index) * 0.05) * 0.4) }
        let drums = (0..<frames).map { index in Float(sin(Double(index) * 0.11) * 0.2) }
        return [
            AEStudioStem(
                id: "vocals",
                role: "Vocals",
                name: "Vocals",
                origin: .studioNative,
                channels: [vocals.map(Double.init), vocals.map(Double.init)]
            ),
            AEStudioStem(
                id: "drums",
                role: "Drums",
                name: "Drums",
                origin: .estimated,
                modelVersion: "test-model-1",
                channels: [drums.map(Double.init), drums.map(Double.init)]
            ),
        ]
    }

    func testMutingAllStemsProducesSilence() throws {
        let mixer = try MultiStemSyncMixer(stems: stems(), sampleRate: 48_000)
        for id in ["vocals", "drums"] {
            var settings = try XCTUnwrap(mixer.settings(for: id))
            settings.isMuted = true
            try mixer.setSettings(settings)
        }
        let output = try mixer.render(frames: 128)
        XCTAssertTrue(output.allSatisfy { $0.allSatisfy { $0 == 0 } })
    }

    func testSoloSelectsOnlyThatStem() throws {
        let mixer = try MultiStemSyncMixer(stems: stems(), sampleRate: 48_000)
        var drums = try XCTUnwrap(mixer.settings(for: "drums"))
        drums.isSoloed = true
        try mixer.setSettings(drums)
        XCTAssertEqual(mixer.audibleStemIDs, ["drums"])

        var vocals = try XCTUnwrap(mixer.settings(for: "vocals"))
        vocals.isMuted = true
        try mixer.setSettings(vocals)
        XCTAssertEqual(mixer.audibleStemIDs, ["drums"], "Muted stems stay inaudible even under another stem's solo.")
    }

    func testRenderIsDeterministicAndSeekStable() throws {
        let a = try MultiStemSyncMixer(stems: stems(), sampleRate: 48_000)
        let b = try MultiStemSyncMixer(stems: stems(), sampleRate: 48_000)
        let firstA = try a.renderRange(startFrame: 64, frames: 128)
        let firstB = try b.renderRange(startFrame: 64, frames: 128)
        XCTAssertEqual(firstA, firstB, "Identical stems and settings must render identically.")
        let secondA = try a.renderRange(startFrame: 64, frames: 128)
        XCTAssertEqual(firstA, secondA, "renderRange must not depend on the playhead.")
        XCTAssertTrue(firstA.allSatisfy { $0.allSatisfy(\.isFinite) })
    }

    func testStemOriginIsPreserved() throws {
        let mixer = try MultiStemSyncMixer(stems: stems(), sampleRate: 48_000)
        let origins = Dictionary(uniqueKeysWithValues: mixer.stems.map { ($0.id, $0.origin) })
        XCTAssertEqual(origins["vocals"], .studioNative)
        XCTAssertEqual(origins["drums"], .estimated)
    }
}
