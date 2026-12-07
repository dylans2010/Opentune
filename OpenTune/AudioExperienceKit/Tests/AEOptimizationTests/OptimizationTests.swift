import XCTest
import Foundation
import AEFoundation
import AEDSP
import AEIntelligence
import AEOptimization

// MARK: - Fixtures

private func validDigest(_ seed: String = "a") -> String {
    var digest = ""
    while digest.count < 64 { digest += seed }
    return String(digest.prefix(64))
}

private func provenance(
    digest: String = validDigest(),
    sampleRate: Double = 48_000,
    channelCount: Int = 2,
    codec: String = "AELC"
) -> AESourceProvenance {
    AESourceProvenance(
        sourceContainer: "wav",
        sourceCodec: codec,
        sampleRate: sampleRate,
        bitDepth: 24,
        channelCount: channelCount,
        sourceDigest: digest
    )
}

private func loudnessMetrics(
    integrated: Double = -14,
    range: Double = 6,
    truePeak: Double = -1
) -> AELoudnessMetrics {
    AELoudnessMetrics(
        integratedLUFS: integrated,
        loudnessRangeLU: range,
        shortTermMaxLUFS: integrated + 1,
        momentaryMaxLUFS: integrated + 2,
        samplePeakDBFS: truePeak,
        truePeakDBTP: truePeak,
        crestFactorDB: 10,
        peakToLoudnessRatioDB: 13,
        rmsDBFS: integrated + 0.7
    )
}

private func intelligence(
    digest: String = validDigest(),
    integrated: Double = -14,
    truePeak: Double = -1,
    beats: [Double] = [],
    downbeats: [Double] = []
) -> AEMusicalIntelligence {
    AEMusicalIntelligence(
        contentDigest: digest,
        durationSeconds: 180,
        beats: beats,
        downbeats: downbeats,
        loudness: loudnessMetrics(integrated: integrated, truePeak: truePeak),
        analyzedAt: Date(timeIntervalSince1970: 1_000_000)
    )
}

private func sine(
    frequency: Double,
    amplitude: Double,
    sampleRate: Double,
    seconds: Double
) -> [Float] {
    let frames = Int(sampleRate * seconds)
    return (0..<frames).map { index in
        Float(amplitude * sin(2 * .pi * frequency * Double(index) / sampleRate))
    }
}

// MARK: - State machine

final class OptimizationStateMachineTests: XCTestCase {
    func testHappyPathReachesOptimized() {
        var state = AEOptimizationState.notAnalyzed
        XCTAssertNoThrow(try AEOptimizationStateMachine.apply(.enqueue, to: &state))
        XCTAssertEqual(state, .queued)
        XCTAssertNoThrow(try AEOptimizationStateMachine.apply(.beginAnalysis, to: &state))
        XCTAssertEqual(state, .analyzing)
        XCTAssertNoThrow(try AEOptimizationStateMachine.apply(.analysisSucceeded, to: &state))
        XCTAssertEqual(state, .optimizing)
        XCTAssertNoThrow(try AEOptimizationStateMachine.apply(.gatesPassed, to: &state))
        XCTAssertEqual(state, .optimized)
        XCTAssertTrue(state.isVerified)
        XCTAssertFalse(state.isInFlight)
    }

    func testFailureAndRetryPaths() {
        var state = AEOptimizationState.queued
        XCTAssertNoThrow(try AEOptimizationStateMachine.apply(.markUnsupported(reason: "no model"), to: &state))
        XCTAssertEqual(state, .unsupported(reason: "no model"))
        XCTAssertTrue(state.isTerminalFailure)
        XCTAssertNoThrow(try AEOptimizationStateMachine.apply(.retry, to: &state))
        XCTAssertEqual(state, .queued)

        state = .analyzing
        XCTAssertNoThrow(try AEOptimizationStateMachine.apply(.analysisFailed(reason: "decode"), to: &state))
        XCTAssertEqual(state, .failed(reason: "decode"))
        XCTAssertNoThrow(try AEOptimizationStateMachine.apply(.invalidate, to: &state))
        XCTAssertEqual(state, .outdated)
        XCTAssertNoThrow(try AEOptimizationStateMachine.apply(.enqueue, to: &state))
        XCTAssertEqual(state, .queued)
    }

    func testPartialAndInvalidationPaths() {
        var state = AEOptimizationState.optimizing
        XCTAssertNoThrow(
            try AEOptimizationStateMachine.apply(.gatesPartiallyPassed(reason: "subset"), to: &state)
        )
        XCTAssertEqual(state, .partiallySupported(reason: "subset"))
        XCTAssertNoThrow(try AEOptimizationStateMachine.apply(.invalidate, to: &state))
        XCTAssertEqual(state, .queued, "Invalidating a partial result re-queues it for a full pass.")

        state = .optimized
        XCTAssertNoThrow(try AEOptimizationStateMachine.apply(.invalidate, to: &state))
        XCTAssertEqual(state, .outdated)
    }

    func testIllegalTransitionsAreRejected() {
        XCTAssertNil(AEOptimizationStateMachine.advance(from: .notAnalyzed, event: .gatesPassed))
        XCTAssertNil(AEOptimizationStateMachine.advance(from: .optimized, event: .enqueue))
        XCTAssertNil(AEOptimizationStateMachine.advance(from: .optimized, event: .retry))
        XCTAssertNil(AEOptimizationStateMachine.advance(from: .failed(reason: "x"), event: .beginAnalysis))
        XCTAssertNil(AEOptimizationStateMachine.advance(from: .queued, event: .gatesPassed))
        XCTAssertNil(AEOptimizationStateMachine.advance(from: .analyzing, event: .enqueue))
        XCTAssertNil(AEOptimizationStateMachine.advance(from: .outdated, event: .analysisSucceeded))
        XCTAssertNil(AEOptimizationStateMachine.advance(from: .unsupported(reason: "x"), event: .invalidate))

        var state = AEOptimizationState.optimized
        XCTAssertThrowsError(try AEOptimizationStateMachine.apply(.enqueue, to: &state)) { error in
            XCTAssertEqual((error as? AEError)?.code, .invalidState)
        }
        XCTAssertEqual(state, .optimized, "A refused transition must not mutate the state.")
    }

    func testCancelReturnsToNotAnalyzedOnlyWhileInFlight() {
        var state = AEOptimizationState.queued
        XCTAssertNoThrow(try AEOptimizationStateMachine.apply(.cancel, to: &state))
        XCTAssertEqual(state, .notAnalyzed)

        state = .optimizing
        XCTAssertNoThrow(try AEOptimizationStateMachine.apply(.cancel, to: &state))
        XCTAssertEqual(state, .notAnalyzed)

        state = .optimized
        XCTAssertNil(AEOptimizationStateMachine.advance(from: state, event: .cancel))
    }
}

// MARK: - Verification gate

final class OptimizationVerificationGateTests: XCTestCase {
    private func evaluate(
        metrics: AEAnalysisMetrics?,
        digest: String = validDigest(),
        computed: String? = nil,
        requirements: AEGateRequirements = AEGateRequirements(),
        allowsPartial: Bool = false,
        mode: AEProcessingMode = .adaptive,
        transitionReady: Bool = false
    ) -> AEVerificationResult {
        VerificationGate.evaluate(
            provenance: provenance(),
            metrics: metrics,
            mode: mode,
            profileDigest: digest,
            computedDigest: computed ?? digest,
            transitionReady: transitionReady,
            containerPresent: false,
            requirements: requirements,
            policyAllowsPartial: allowsPartial
        )
    }

    private var goodMetrics: AEAnalysisMetrics {
        AEAnalysisMetrics(
            integratedLUFS: -14,
            loudnessRangeLU: 6,
            truePeakDBTP: -1,
            analysisVersion: "test-1"
        )
    }

    func testCannotBecomeOptimizedWithoutAnalysis() {
        let result = evaluate(metrics: nil)
        XCTAssertFalse(result.passedRequired)
        XCTAssertNotEqual(result.state, .optimized)
        guard case .failed = result.state else {
            return XCTFail("Expected .failed, got \(result.state)")
        }
        XCTAssertTrue(result.failedRequired.contains { $0.title == "Musical analysis" })
    }

    func testCannotBecomeOptimizedWithBrokenChecksum() {
        let result = evaluate(metrics: goodMetrics, digest: validDigest("b"), computed: validDigest("c"))
        XCTAssertFalse(result.passedRequired)
        XCTAssertNotEqual(result.state, .optimized)
        let checksum = result.checks.first { $0.id == "profileChecksum" }
        XCTAssertEqual(checksum?.passed, false)
    }

    func testCannotBecomeOptimizedWithInvalidProvenance() {
        let result = VerificationGate.evaluate(
            provenance: provenance(digest: ""),
            metrics: goodMetrics,
            mode: .adaptive,
            profileDigest: validDigest(),
            computedDigest: validDigest(),
            transitionReady: false,
            containerPresent: false,
            requirements: AEGateRequirements()
        )
        XCTAssertFalse(result.passedRequired)
        XCTAssertEqual(result.checks.first { $0.id == "integrity" }?.passed, false)
        XCTAssertNotEqual(result.state, .optimized)
    }

    func testOptimizedOnlyWhenEveryRequiredGateRanAndPassed() {
        let result = evaluate(metrics: goodMetrics)
        XCTAssertTrue(result.passedRequired)
        XCTAssertEqual(result.state, .optimized)
        XCTAssertTrue(result.checks.filter(\.isRequired).allSatisfy { $0.passed && $0.wasEvaluated })
    }

    func testRequiredTransitionMetadataBlocksOptimization() {
        let requirements = AEGateRequirements(requiresTransitionMetadata: true)
        let result = evaluate(metrics: goodMetrics, requirements: requirements, transitionReady: false)
        XCTAssertFalse(result.passedRequired)
        XCTAssertNotEqual(result.state, .optimized)

        let satisfied = evaluate(metrics: goodMetrics, requirements: requirements, transitionReady: true)
        XCTAssertTrue(satisfied.passedRequired)
        XCTAssertEqual(satisfied.state, .optimized)
    }

    func testPartialPolicyNeverReportsOptimized() {
        var requirements = AEGateRequirements()
        requirements.requiresTransitionMetadata = true
        let result = evaluate(
            metrics: goodMetrics,
            requirements: requirements,
            allowsPartial: true,
            transitionReady: false
        )
        XCTAssertFalse(result.passedRequired)
        guard case .partiallySupported = result.state else {
            return XCTFail("Expected .partiallySupported, got \(result.state)")
        }
        XCTAssertFalse(result.state == .optimized)
        XCTAssertTrue(result.policyAllowsPartial)
    }

    func testOutOfRangeMeasurementsFailTheAnalysisGate() {
        let metrics = AEAnalysisMetrics(integratedLUFS: 40, truePeakDBTP: 100)
        let result = evaluate(metrics: metrics)
        XCTAssertFalse(result.passedRequired)
        XCTAssertEqual(result.checks.first { $0.id == "analysis" }?.passed, false)
    }

    func testNotEvaluatedRequiredGateBlocksPass() {
        let requirements = AEGateRequirements(requiresContainer: true)
        let result = evaluate(metrics: goodMetrics, requirements: requirements)
        let container = result.checks.first { $0.id == "nativeContainer" }
        XCTAssertEqual(container?.wasEvaluated, true)
        XCTAssertEqual(container?.passed, false)
        XCTAssertFalse(result.passedRequired)
    }
}

// MARK: - Planner and loudness

final class OptimizationPlannerTests: XCTestCase {
    private let sampleRate = 48_000.0

    private func plan(
        amplitude: Double,
        mode: AEProcessingMode = .adaptive,
        targetLUFS: Double = -14
    ) throws -> (plan: (steps: [AEProcessingStep], loudness: AELoudnessRecord?), measured: AELoudnessMetrics) {
        let channel = sine(frequency: 997, amplitude: amplitude, sampleRate: sampleRate, seconds: 6)
        let measured = try XCTUnwrap(
            LoudnessAnalyzer().analyze(channels: [channel, channel], sampleRate: sampleRate)
        )
        var configuration = AEConfiguration()
        configuration.mode = mode
        configuration.quality.loudnessMode = .track
        configuration.quality.targetLUFS = targetLUFS
        configuration.adaptive.eqBands = []
        configuration.customEQ = []
        configuration.adaptive.iso226Compensation = false
        configuration.adaptive.dynamicRangeManagement = false
        configuration.immersive.isEnabled = false
        configuration.acoustics.isEnabled = false
        let policy = AEOptimizationPolicy(configuration: configuration, environment: .standard)
        let track = AETrackDescriptor(id: "track-1", title: "Signal", provenance: provenance())
        let result = AEOptimizationPlanner.plan(
            track: track,
            provenance: provenance(),
            intelligence: intelligence(integrated: measured.integratedLUFS, truePeak: measured.truePeakDBTP),
            configuration: configuration,
            policy: policy,
            environment: .standard
        )
        return (result, measured)
    }

    func testQuietMaterialGetsPositiveGainTowardTarget() throws {
        let result = try plan(amplitude: 0.01)
        let record = try XCTUnwrap(result.plan.loudness)
        XCTAssertEqual(record.trackLUFS, result.measured.integratedLUFS, accuracy: 0.001)
        XCTAssertEqual(record.targetLUFS, -14, accuracy: 0.0001)
        XCTAssertGreaterThan(record.appliedGainDB, 0)
        let expected = min(
            -14 - result.measured.integratedLUFS,
            -1 - result.measured.truePeakDBTP
        )
        XCTAssertEqual(record.appliedGainDB, expected, accuracy: 0.0001)
        XCTAssertTrue(result.plan.steps.contains { $0.kind == .loudnessGain })
    }

    func testLoudMaterialIsAttenuatedOrPeakLimited() throws {
        let result = try plan(amplitude: 0.95)
        let record = try XCTUnwrap(result.plan.loudness)
        XCTAssertLessThan(record.appliedGainDB, 0.5)
        XCTAssertLessThanOrEqual(record.truePeakDBTP + record.appliedGainDB, -1 + 0.01)
    }

    func testApplyingRecordedGainMatchesMeasuredLoudnessChange() throws {
        let result = try plan(amplitude: 0.02)
        let record = try XCTUnwrap(result.plan.loudness)
        let channels = [
            sine(frequency: 997, amplitude: 0.02, sampleRate: sampleRate, seconds: 6),
            sine(frequency: 997, amplitude: 0.02, sampleRate: sampleRate, seconds: 6),
        ]
        let linear = pow(10, record.appliedGainDB / 20)
        let gained = channels.map { $0.map { $0 * Float(linear) } }
        let after = try XCTUnwrap(LoudnessAnalyzer().analyze(channels: gained, sampleRate: sampleRate))
        XCTAssertEqual(after.integratedLUFS, result.measured.integratedLUFS + record.appliedGainDB, accuracy: 0.1)
    }

    func testPassthroughPolicyEmitsNoSteps() {
        var configuration = AEConfiguration()
        configuration.mode = .originalAudio
        let policy = AEOptimizationPolicy(configuration: configuration, environment: .standard)
        XCTAssertTrue(policy.isPassthrough)
        let result = AEOptimizationPlanner.plan(
            track: AETrackDescriptor(id: "track-1", title: "Signal", provenance: provenance()),
            provenance: provenance(),
            intelligence: intelligence(),
            configuration: configuration,
            policy: policy,
            environment: .standard
        )
        XCTAssertTrue(result.steps.isEmpty)
        XCTAssertNil(result.loudness)
    }

    func testLimiterIsAlwaysTheLastStep() throws {
        let result = try plan(amplitude: 0.02)
        XCTAssertEqual(result.plan.steps.last?.kind, .limiter)
    }
}

// MARK: - Profile identity and invalidation

final class OptimizationProfileTests: XCTestCase {
    private func makeProfile(
        digest: String = validDigest(),
        settingsDigest: String = "settings-1",
        gain: Double = 2
    ) -> AEOptimizationProfile {
        let provenance = provenance(digest: digest)
        let metrics = AEAnalysisMetrics(
            integratedLUFS: -16,
            loudnessRangeLU: 5,
            truePeakDBTP: -1,
            analysisVersion: "test-1"
        )
        let key = ProfileInvalidationHash.key(
            contentFingerprint: digest,
            analysisVersion: metrics.analysisVersion,
            profileSchemaVersion: AEOptimizationProfile.currentSchemaVersion,
            formatSpecVersion: AEVersionInfo.containerSpecVersion,
            settingsDigest: settingsDigest
        )
        var profile = AEOptimizationProfile(
            trackID: "track-1",
            contentDigest: digest,
            provenance: provenance,
            metrics: metrics,
            processingMode: .adaptive,
            steps: [
                AEProcessingStep(
                    id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
                    kind: .loudnessGain,
                    gainDB: gain
                ),
                AEProcessingStep(
                    id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!,
                    kind: .limiter
                ),
            ],
            invalidationKey: key,
            createdAt: Date(timeIntervalSince1970: 0)
        )
        profile.seal()
        return profile
    }

    func testSealedProfileDigestIsDeterministic() {
        let first = makeProfile()
        let second = makeProfile()
        XCTAssertEqual(first.profileDigest, second.profileDigest)
        XCTAssertEqual(first.profileDigest.count, 64)
        XCTAssertTrue(first.isDigestValid())
    }

    /// The digest covers the whole step record, including the step UUID. Two independently built
    /// plans with identical evidence therefore seal to different digests. This is recorded as a
    /// Step IDs are local editing identities, not part of the sound, so they are excluded from the
    /// digest: identical evidence must seal identically regardless of UUIDs.
    func testStepIdentityIsExcludedFromTheDigest() {
        let first = AEProcessingStep(kind: .limiter)
        let second = AEProcessingStep(kind: .limiter)
        XCTAssertNotEqual(first.id, second.id)

        func profile(with step: AEProcessingStep) -> AEOptimizationProfile {
            var profile = AEOptimizationProfile(
                trackID: "track-1",
                contentDigest: validDigest(),
                provenance: provenance(),
                metrics: AEAnalysisMetrics(integratedLUFS: -14, truePeakDBTP: -1),
                processingMode: .adaptive,
                steps: [step],
                createdAt: Date(timeIntervalSince1970: 0)
            )
            profile.seal()
            return profile
        }
        XCTAssertEqual(profile(with: first).profileDigest, profile(with: second).profileDigest)
    }

    func testDigestChangesWithThePlan() {
        let base = makeProfile()
        let changed = makeProfile(gain: 3)
        XCTAssertNotEqual(base.profileDigest, changed.profileDigest)
    }

    func testTamperingInvalidatesTheDigest() {
        var profile = makeProfile()
        XCTAssertTrue(profile.isDigestValid())
        profile.trackID = "tampered"
        XCTAssertFalse(profile.isDigestValid())
        XCTAssertFalse(profile.isVerified)
    }

    func testSourceDigestChangeMarksProfileOutdated() {
        let profile = makeProfile()
        let key = ProfileInvalidationHash.key(for: profile, settingsDigest: "settings-1")
        XCTAssertFalse(
            ProfileInvalidationHash.isOutdated(
                profile: profile,
                currentContentFingerprint: profile.contentDigest,
                analysisVersion: profile.metrics.analysisVersion,
                formatSpecVersion: AEVersionInfo.containerSpecVersion,
                settingsDigest: "settings-1"
            )
        )
        XCTAssertEqual(key, profile.invalidationKey)
        XCTAssertTrue(
            ProfileInvalidationHash.isOutdated(
                profile: profile,
                currentContentFingerprint: validDigest("b"),
                analysisVersion: profile.metrics.analysisVersion,
                formatSpecVersion: AEVersionInfo.containerSpecVersion,
                settingsDigest: "settings-1"
            )
        )
    }

    func testSettingsDigestIgnoresUnrelatedChangesAndTracksPlanSettings() {
        var configuration = AEConfiguration()
        let base = ProfileInvalidationHash.settingsDigest(configuration)
        configuration.autoOptimize.toggle()
        XCTAssertEqual(ProfileInvalidationHash.settingsDigest(configuration), base, "A queue toggle is not part of the plan.")

        configuration.quality.targetLUFS = -18
        XCTAssertNotEqual(ProfileInvalidationHash.settingsDigest(configuration), base)
    }
}

// MARK: - Engine integration

final class OptimizationEngineTests: XCTestCase {
    private func configuration(requiresTransitions: Bool) -> AEConfiguration {
        var configuration = AEConfiguration()
        configuration.mode = .adaptive
        configuration.intelligence.transitionOptimization = requiresTransitions
        configuration.customEQ = []
        configuration.adaptive.eqBands = []
        configuration.adaptive.iso226Compensation = false
        configuration.adaptive.dynamicRangeManagement = false
        configuration.immersive.isEnabled = false
        configuration.acoustics.isEnabled = false
        return configuration
    }

    func testEngineOnlyMarksOptimizedWithCompleteEvidence() async throws {
        let engine = AEOptimizationEngine()
        let track = AETrackDescriptor(
            id: "track-1",
            title: "Signal",
            provenance: provenance()
        )
        let profile = try await engine.optimize(
            track: track,
            intelligence: intelligence(),
            configuration: configuration(requiresTransitions: false)
        )
        XCTAssertTrue(profile.verification.passedRequired)
        XCTAssertEqual(profile.state, .optimized)
        XCTAssertTrue(profile.isDigestValid())
        XCTAssertEqual(profile.contentDigest, validDigest())
    }

    func testEngineStaysUnverifiedWhenTransitionsAreRequiredButMissing() async throws {
        let engine = AEOptimizationEngine()
        let profile = try await engine.optimize(
            track: AETrackDescriptor(id: "track-1", title: "Signal", provenance: provenance()),
            intelligence: intelligence(),
            configuration: configuration(requiresTransitions: true)
        )
        XCTAssertFalse(profile.verification.passedRequired)
        XCTAssertNotEqual(profile.state, .optimized)
        XCTAssertFalse(profile.isVerified)
    }

    func testEngineWithoutAnalysisDoesNotClaimOptimized() async throws {
        let engine = AEOptimizationEngine()
        let profile = try await engine.optimize(
            track: AETrackDescriptor(id: "track-1", title: "Signal", provenance: provenance()),
            intelligence: nil,
            configuration: configuration(requiresTransitions: false)
        )
        XCTAssertNotEqual(profile.state, .optimized)
        XCTAssertFalse(profile.verification.passedRequired)
        let analysis = profile.verification.checks.first { $0.id == "analysis" }
        XCTAssertEqual(analysis?.passed, false)
    }

    func testEngineRejectsEmptyTrackIdentifier() async {
        let engine = AEOptimizationEngine()
        do {
            _ = try await engine.optimize(
                track: AETrackDescriptor(id: "", title: "Signal"),
                intelligence: intelligence(),
                configuration: configuration(requiresTransitions: false)
            )
            XCTFail("An empty track identifier must be rejected.")
        } catch {
            XCTAssertEqual((error as? AEError)?.code, .invalidArgument)
        }
    }

    func testEngineIsDeterministicForIdenticalEvidence() async throws {
        let engine = AEOptimizationEngine()
        let config = configuration(requiresTransitions: false)
        let track = AETrackDescriptor(id: "track-1", title: "Signal", provenance: provenance())
        let first = try await engine.optimize(track: track, intelligence: intelligence(), configuration: config)
        let second = try await engine.optimize(track: track, intelligence: intelligence(), configuration: config)
        XCTAssertEqual(first.profileDigest, second.profileDigest)
        XCTAssertEqual(first.steps.map(\.kind), second.steps.map(\.kind))
    }
}
