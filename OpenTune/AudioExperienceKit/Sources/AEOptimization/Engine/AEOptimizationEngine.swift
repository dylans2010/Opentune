import AECodec
import AEDSP
import AEFoundation
import AEFormat
import AEIntelligence
import Foundation

// MARK: - Environment

/// Everything outside the track that changes the plan.
public struct AEOptimizationEnvironment: Codable, Sendable, Hashable {
    public var thermal: AEGovernorSnapshot.Thermal
    public var isLowPowerMode: Bool
    public var batteryLevel: Double?
    public var isCharging: Bool
    public var freeDiskBytes: Int64?
    public var outputSampleRate: Double?
    public var outputBitDepth: Int?
    public var routeTransport: AEHardwareRoute.Transport?
    public var routeIsExclusive: Bool

    public init(
        thermal: AEGovernorSnapshot.Thermal = .nominal,
        isLowPowerMode: Bool = false,
        batteryLevel: Double? = nil,
        isCharging: Bool = true,
        freeDiskBytes: Int64? = nil,
        outputSampleRate: Double? = nil,
        outputBitDepth: Int? = nil,
        routeTransport: AEHardwareRoute.Transport? = nil,
        routeIsExclusive: Bool = false
    ) {
        self.thermal = thermal
        self.isLowPowerMode = isLowPowerMode
        self.batteryLevel = batteryLevel
        self.isCharging = isCharging
        self.freeDiskBytes = freeDiskBytes
        self.outputSampleRate = outputSampleRate
        self.outputBitDepth = outputBitDepth
        self.routeTransport = routeTransport
        self.routeIsExclusive = routeIsExclusive
    }

    public static let standard = AEOptimizationEnvironment()

    public var pressure: AEResourcePressure {
        switch thermal {
        case .nominal: isLowPowerMode ? .elevated : .nominal
        case .fair: .elevated
        case .serious: .serious
        case .critical: .critical
        }
    }

    public var isWirelessRoute: Bool {
        routeTransport?.isWireless ?? false
    }
}

// MARK: - Policy

/// The resolved policy for one optimization pass.
public struct AEOptimizationPolicy: Codable, Sendable, Hashable {
    public var mode: AEProcessingMode
    public var targetLUFS: Double
    public var limiterCeilingDBTP: Double
    public var quality: AEDSPQualityPlan
    public var allowsPartialVerification: Bool
    public var requiresTransitionMetadata: Bool
    public var requiresNativeContainer: Bool
    public var isUserInitiatedExport: Bool

    public init(
        mode: AEProcessingMode,
        targetLUFS: Double = -14,
        limiterCeilingDBTP: Double = -1,
        quality: AEDSPQualityPlan = QualitySheddingPolicy.fullQuality,
        allowsPartialVerification: Bool = false,
        requiresTransitionMetadata: Bool = false,
        requiresNativeContainer: Bool = false,
        isUserInitiatedExport: Bool = false
    ) {
        self.mode = mode
        self.targetLUFS = min(max(targetLUFS, -40), -5)
        self.limiterCeilingDBTP = min(max(limiterCeilingDBTP, -12), 0)
        self.quality = quality
        self.allowsPartialVerification = allowsPartialVerification
        self.requiresTransitionMetadata = requiresTransitionMetadata
        self.requiresNativeContainer = requiresNativeContainer
        self.isUserInitiatedExport = isUserInitiatedExport
    }

    public init(configuration: AEConfiguration, environment: AEOptimizationEnvironment) {
        self.init(
            mode: configuration.mode,
            targetLUFS: configuration.quality.targetLUFS,
            limiterCeilingDBTP: -1,
            quality: QualitySheddingPolicy.plan(pressure: environment.pressure),
            allowsPartialVerification: false,
            requiresTransitionMetadata: configuration.intelligence.transitionOptimization,
            requiresNativeContainer: false,
            isUserInitiatedExport: false
        )
    }

    public var isPassthrough: Bool {
        mode == .originalAudio || quality.isStereoSafePassthrough
    }
}

// MARK: - Events and state machine

public enum AEOptimizationEvent: Codable, Sendable, Hashable {
    case enqueue
    case beginAnalysis
    case analysisSucceeded
    case analysisFailed(reason: String)
    case beginOptimization
    case gatesPassed
    case gatesPartiallyPassed(reason: String)
    case gatesFailed(reason: String)
    case markUnsupported(reason: String)
    case invalidate
    case cancel
    case retry
}

/// The optimization lifecycle.
public enum AEOptimizationStateMachine {
    /// Pure transition function. `nil` means the event is illegal from that state.
    public static func advance(from state: AEOptimizationState, event: AEOptimizationEvent) -> AEOptimizationState? {
        switch (state, event) {
        case (.notAnalyzed, .enqueue), (.outdated, .enqueue), (.outdated, .retry),
             (.failed, .retry), (.unsupported, .retry), (.partiallySupported, .invalidate):
            return .queued
        case (.queued, .beginAnalysis):
            return .analyzing
        case (.queued, .cancel):
            return .notAnalyzed
        case (.queued, .markUnsupported(let reason)):
            return .unsupported(reason: reason)
        case (.analyzing, .analysisSucceeded):
            return .optimizing
        case (.analyzing, .beginOptimization):
            return .optimizing
        case (.analyzing, .analysisFailed(let reason)):
            return .failed(reason: reason)
        case (.analyzing, .markUnsupported(let reason)), (.optimizing, .markUnsupported(let reason)):
            return .unsupported(reason: reason)
        case (.analyzing, .cancel), (.optimizing, .cancel):
            return .notAnalyzed
        case (.optimizing, .gatesPassed):
            return .optimized
        case (.optimizing, .gatesPartiallyPassed(let reason)):
            return .partiallySupported(reason: reason)
        case (.optimizing, .gatesFailed(let reason)):
            return .failed(reason: reason)
        case (.optimized, .invalidate):
            return .outdated
        case (.optimized, .analysisFailed(let reason)), (.optimized, .gatesFailed(let reason)):
            return .failed(reason: reason)
        case (.optimized, .enqueue), (.optimized, .retry):
            return nil
        case (.failed, .invalidate), (.outdated, .invalidate):
            return .outdated
        default:
            return nil
        }
    }

    /// Applies an event or throws when the host attempts an illegal transition.
    public static func apply(
        _ event: AEOptimizationEvent,
        to state: inout AEOptimizationState
    ) throws(AEError) {
        guard let next = advance(from: state, event: event) else {
            throw .invalidState("Event \(event) is not valid from \(state.displayName).")
        }
        state = next
    }
}

private extension AEOptimizationState {
    init(displayName: String) { self = .notAnalyzed }
}

// MARK: - Planner

/// Pure planning logic, separated from the actor so it is deterministic and testable.
public enum AEOptimizationPlanner {

    public static func plan(
        track: AETrackDescriptor,
        provenance: AESourceProvenance,
        intelligence: AEMusicalIntelligence?,
        configuration: AEConfiguration,
        policy: AEOptimizationPolicy,
        environment: AEOptimizationEnvironment
    ) -> (steps: [AEProcessingStep], loudness: AELoudnessRecord?) {
        guard !policy.isPassthrough else { return ([], nil) }

        var steps: [AEProcessingStep] = []
        var loudnessRecord: AELoudnessRecord?

        // 1. Loudness normalisation is a linear gain, never compression.
        if let measured = intelligence?.loudness,
           configuration.quality.loudnessMode != .off {
            let target = AELoudnessTarget(targetLUFS: policy.targetLUFS, ceilingDBTP: policy.limiterCeilingDBTP)
            let plan = LoudnessGainPlanner.trackGain(
                trackLUFS: measured.integratedLUFS,
                truePeakDBTP: measured.truePeakDBTP,
                target: target
            )
            loudnessRecord = AELoudnessRecord(plan: plan)
            if abs(plan.gainDB) >= 0.05 {
                steps.append(
                    AEProcessingStep(
                        kind: .loudnessGain,
                        gainDB: plan.gainDB,
                        note: plan.isPeakLimited
                            ? "Loudness target limited by the true-peak ceiling."
                            : "Linear gain to the configured loudness target."
                    )
                )
            }
        }

        // 2. Parametric / ISO 226 correction.
        var eqBands = configuration.adaptive.eqBands + configuration.customEQ
        if configuration.adaptive.iso226Compensation {
            eqBands.append(
                AEEQBand(
                    type: .lowShelf,
                    frequency: 105,
                    gainDB: 4.5,
                    q: 0.707,
                    isEnabled: true
                )
            )
            eqBands.append(
                AEEQBand(
                    type: .highShelf,
                    frequency: 3_500,
                    gainDB: 2.0,
                    q: 0.707,
                    isEnabled: true
                )
            )
        }
        if !eqBands.isEmpty, configuration.mode != .originalAudio {
            steps.append(
                AEProcessingStep(
                    kind: .parametricEQ,
                    eqBands: eqBands,
                    note: policy.quality.isLinearPhaseEQ
                        ? "Linear-phase correction, PDC compensated."
                        : "Minimum-phase correction."
                )
            )
        }

        // 3. Dynamic EQ (only bands that actually have dynamic mode enabled).
        let dynamicBands = eqBands.filter(\.isDynamic)
        if !dynamicBands.isEmpty {
            steps.append(
                AEProcessingStep(
                    kind: .dynamicEQ,
                    eqBands: dynamicBands,
                    note: "\(dynamicBands.count) band(s) with program-dependent gain."
                )
            )
        }

        // 4. Dynamic range management, explicitly separate from loudness.
        if configuration.adaptive.dynamicRangeManagement, policy.mode != .immersive {
            steps.append(
                AEProcessingStep(
                    kind: .compressor,
                    compressor: AECompressorParameters(thresholdDB: -20, ratio: 2.5),
                    note: "Explicit dynamic range management (not loudness normalisation)."
                )
            )
        }

        // 5. Spatial rendering.
        if configuration.immersive.isEnabled,
           policy.mode == .immersive || policy.mode == .studio,
           policy.quality.isStereoImmersiveEnabled {
            steps.append(
                AEProcessingStep(
                    kind: .spatializer,
                    spatial: AESpatialNodeParameters(
                        azimuthDegrees: 0,
                        elevationDegrees: 0,
                        spreadDegrees: 30,
                        order: min(configuration.immersive.hoaOrder, policy.quality.hoaOrder)
                    ),
                    note: "Stereo immersive rendering; not native artist-authored objects."
                )
            )
        }

        // 6. Acoustic environment.
        if configuration.acoustics.isEnabled, policy.quality.isAcousticRoomEnabled {
            steps.append(
                AEProcessingStep(
                    kind: .acousticRoom,
                    roomPreset: configuration.acoustics.preset,
                    note: "Optional virtual acoustic environment."
                )
            )
        }

        // 7. Studio.
        if policy.mode == .studio {
            steps.append(
                AEProcessingStep(
                    kind: .stemMixer,
                    note: "Stem mix resolved by the Studio tier; native stems preferred."
                )
            )
        }

        // 8. Rate conversion and dithering only when the output really differs.
        if let outputRate = environment.outputSampleRate,
           outputRate > 0,
           abs(outputRate - provenance.sampleRate) > 0.5 {
            steps.append(
                AEProcessingStep(
                    kind: .resampler,
                    inputSampleRate: provenance.sampleRate,
                    outputSampleRate: outputRate,
                    note: "Hardware rate differs from the source rate."
                )
            )
        }
        if let outputBits = environment.outputBitDepth, outputBits < provenance.bitDepth {
            steps.append(
                AEProcessingStep(
                    kind: .dither,
                    ditherBits: outputBits,
                    ditherMode: configuration.quality.dither,
                    note: "Bit-depth reduction with \(configuration.quality.dither.displayName) dither."
                )
            )
        }

        // 9. True-peak safety. Always last.
        if !steps.isEmpty {
            steps.append(
                AEProcessingStep(
                    kind: .limiter,
                    limiter: AELimiterConfiguration(
                        ceilingDBTP: policy.limiterCeilingDBTP,
                        oversamplingFactor: policy.quality.oversamplingFactor
                    ),
                    note: "Guarantees the configured true-peak ceiling."
                )
            )
        }

        return (steps, loudnessRecord)
    }

    public static func transitionReadiness(
        intelligence: AEMusicalIntelligence?,
        configuration: AEConfiguration
    ) -> Bool {
        guard configuration.intelligence.transitionOptimization, let intelligence else { return false }
        guard intelligence.tempo != nil else { return false }
        return intelligence.downbeats.count >= 2 && !intelligence.beats.isEmpty
    }
}

// MARK: - Engine actor

/// The optimization orchestrator. Long-running work yields and checks cancellation between stages.
public actor AEOptimizationEngine {
    public init() {}

    public func optimize(
        track: AETrackDescriptor,
        intelligence: AEMusicalIntelligence?,
        configuration: AEConfiguration,
        environment: AEOptimizationEnvironment = .standard,
        policy: AEOptimizationPolicy? = nil,
        progress: (@Sendable (AEProgressUpdate) -> Void)? = nil
    ) async throws(AEError) -> AEOptimizationProfile {
        guard !track.id.isEmpty else { throw .invalid("A track identifier is required.") }
        if Task.isCancelled { throw .cancelled() }

        let resolvedPolicy = policy ?? AEOptimizationPolicy(configuration: configuration, environment: environment)
        let provenance = track.provenance ?? AESourceProvenance(
            sourceContainer: "unknown",
            sourceCodec: "unknown",
            sampleRate: 0,
            bitDepth: 0,
            channelCount: 0,
            sourceDigest: ""
        )

        progress?(AEProgressUpdate(phase: .optimizing, completedUnits: 0.1, totalUnits: 1, message: "Resolving processing plan"))
        if Task.isCancelled { throw .cancelled() }

        let compiled = AEOptimizationPlanner.plan(
            track: track,
            provenance: provenance,
            intelligence: intelligence,
            configuration: configuration,
            policy: resolvedPolicy,
            environment: environment
        )

        progress?(AEProgressUpdate(phase: .verifying, completedUnits: 0.6, totalUnits: 1, message: "Verifying evidence"))
        if Task.isCancelled { throw .cancelled() }

        let metrics = intelligence?.metrics ?? AEAnalysisMetrics()
        let digestSource = intelligence?.contentDigest ?? provenance.sourceDigest
        let containerDecision = ContainerVsSidecarPolicy.decide(
            provenance: provenance,
            configuration: configuration,
            isUserInitiated: resolvedPolicy.isUserInitiatedExport,
            hasNativeStems: provenance.isNativeContainer && !provenance.stemsAreEstimated,
            hasNativeSpatialObjects: provenance.isNativeContainer && !provenance.objectsAreEstimated
        )
        let transitionReady = AEOptimizationPlanner.transitionReadiness(
            intelligence: intelligence,
            configuration: configuration
        )

        let settingsDigest = ProfileInvalidationHash.settingsDigest(configuration)
        let invalidationKey = ProfileInvalidationHash.key(
            contentFingerprint: digestSource,
            analysisVersion: metrics.analysisVersion,
            profileSchemaVersion: AEOptimizationProfile.currentSchemaVersion,
            formatSpecVersion: AEVersionInfo.containerSpecVersion,
            settingsDigest: settingsDigest
        )

        let requirements = AEGateRequirements(
            requiresIntegrity: true,
            requiresAnalysis: resolvedPolicy.mode != .originalAudio,
            requiresProfileChecksum: true,
            requiresTransitionMetadata: resolvedPolicy.requiresTransitionMetadata,
            requiresContainer: resolvedPolicy.requiresNativeContainer
                || containerDecision.decision == .nativeContainer && resolvedPolicy.isUserInitiatedExport
        )

        var profile = AEOptimizationProfile(
            trackID: track.id,
            contentDigest: digestSource,
            provenance: provenance,
            metrics: metrics,
            processingMode: resolvedPolicy.mode,
            steps: compiled.steps,
            loudness: compiled.loudness,
            transitionReady: transitionReady,
            capabilities: capabilities(for: track, provenance: provenance, decision: containerDecision),
            invalidationKey: invalidationKey
        )
        profile.seal()

        let verification = VerificationGate.evaluate(
            provenance: provenance,
            metrics: intelligence?.metrics,
            mode: resolvedPolicy.mode,
            profileDigest: profile.profileDigest,
            computedDigest: AEOptimizationProfile.computeDigest(profile),
            transitionReady: transitionReady,
            containerPresent: provenance.isNativeContainer,
            requirements: requirements,
            policyAllowsPartial: resolvedPolicy.allowsPartialVerification
        )

        profile.verification = verification
        if !verification.passedRequired {
            // Preserve the honest state; the host can still play the track.
            profile.verification.state = verification.state
        }

        progress?(AEProgressUpdate(phase: .finished, completedUnits: 1, totalUnits: 1, message: verification.summary))
        return profile
    }

    private func capabilities(
        for track: AETrackDescriptor,
        provenance: AESourceProvenance,
        decision: AEContainerDecision
    ) -> AECapabilityMatrix {
        var matrix = AECapabilityMatrix()
        matrix.decodeLossy = provenance.isLossyOrigin
        matrix.nativeStems = provenance.isNativeContainer && !provenance.stemsAreEstimated
        matrix.nativeSpatialObjects = provenance.isNativeContainer && !provenance.objectsAreEstimated
        matrix.containerWrite = decision.decision == .nativeContainer
        if provenance.isLossyOrigin {
            matrix.limitations.append("Lossy origin: decoding is bit-exact to the encoded file, not to the original master.")
        }
        if decision.decision != .nativeContainer {
            matrix.limitations.append("Metadata sidecar only; no native container was written.")
        }
        return matrix
    }
}
