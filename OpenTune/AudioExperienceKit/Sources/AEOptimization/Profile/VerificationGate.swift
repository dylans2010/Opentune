import AEFoundation
import AEDSP
import AEIntelligence
import Foundation

// MARK: - Requirements

/// Which gates must actually run and pass before a profile may claim `.optimized`.
public struct AEGateRequirements: Codable, Sendable, Hashable {
    public var requiresIntegrity: Bool
    public var requiresAnalysis: Bool
    public var requiresProfileChecksum: Bool
    public var requiresTransitionMetadata: Bool
    public var requiresContainer: Bool

    public init(
        requiresIntegrity: Bool = true,
        requiresAnalysis: Bool = true,
        requiresProfileChecksum: Bool = true,
        requiresTransitionMetadata: Bool = false,
        requiresContainer: Bool = false
    ) {
        self.requiresIntegrity = requiresIntegrity
        self.requiresAnalysis = requiresAnalysis
        self.requiresProfileChecksum = requiresProfileChecksum
        self.requiresTransitionMetadata = requiresTransitionMetadata
        self.requiresContainer = requiresContainer
    }

    public static let full = AEGateRequirements(
        requiresIntegrity: true,
        requiresAnalysis: true,
        requiresProfileChecksum: true,
        requiresTransitionMetadata: true,
        requiresContainer: false
    )
}

// MARK: - Result

/// One explicit gate result. `wasEvaluated` distinguishes "passed" from "not run".
public struct AEVerificationCheck: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var title: String
    public var passed: Bool
    public var wasEvaluated: Bool
    public var isRequired: Bool
    public var detail: String

    public init(
        id: String,
        title: String,
        passed: Bool,
        wasEvaluated: Bool = true,
        isRequired: Bool,
        detail: String
    ) {
        self.id = id
        self.title = title
        self.passed = passed
        self.wasEvaluated = wasEvaluated
        self.isRequired = isRequired
        self.detail = detail
    }
}

/// The verified outcome of a profile.
public struct AEVerificationResult: Codable, Sendable, Hashable {
    public var checks: [AEVerificationCheck]
    public var passedRequired: Bool
    public var state: AEOptimizationState
    public var evaluatedAt: Date
    public var policyAllowsPartial: Bool

    public init(
        checks: [AEVerificationCheck],
        passedRequired: Bool,
        state: AEOptimizationState,
        evaluatedAt: Date = Date(),
        policyAllowsPartial: Bool = false
    ) {
        self.checks = checks
        self.passedRequired = passedRequired
        self.state = state
        self.evaluatedAt = evaluatedAt
        self.policyAllowsPartial = policyAllowsPartial
    }

    public static let pending = AEVerificationResult(
        checks: [],
        passedRequired: false,
        state: .notAnalyzed
    )

    public var failedRequired: [AEVerificationCheck] {
        checks.filter { $0.isRequired && (!$0.passed || !$0.wasEvaluated) }
    }

    public var summary: String {
        let passed = checks.filter(\.passed).count
        return "\(state.displayName) · \(passed)/\(checks.count) gates"
    }
}

// MARK: - Gate

/// Evaluates a profile's evidence. It never upgrades a state: missing evidence remains missing.
public enum VerificationGate {
    public static func evaluate(
        provenance: AESourceProvenance,
        metrics: AEAnalysisMetrics?,
        mode: AEProcessingMode,
        profileDigest: String,
        computedDigest: String,
        transitionReady: Bool,
        containerPresent: Bool,
        requirements: AEGateRequirements,
        policyAllowsPartial: Bool = false
    ) -> AEVerificationResult {
        var checks: [AEVerificationCheck] = []

        // 1. Source integrity.
        let integrityProblems = integrityIssues(provenance)
        checks.append(
            AEVerificationCheck(
                id: "integrity",
                title: "Source integrity",
                passed: requirements.requiresIntegrity ? integrityProblems.isEmpty : true,
                wasEvaluated: requirements.requiresIntegrity,
                isRequired: requirements.requiresIntegrity,
                detail: integrityProblems.isEmpty
                    ? "Provenance is complete and the source digest is present."
                    : integrityProblems.joined(separator: " ")
            )
        )

        // 2. Required musical analysis with finite, in-bounds outputs.
        let analysis = analysisIssues(metrics: metrics, mode: mode)
        checks.append(
            AEVerificationCheck(
                id: "analysis",
                title: "Musical analysis",
                passed: requirements.requiresAnalysis ? analysis.issues.isEmpty : true,
                wasEvaluated: requirements.requiresAnalysis,
                isRequired: requirements.requiresAnalysis,
                detail: analysis.issues.isEmpty
                    ? "Loudness, true peak and spectral measurements are present and finite."
                    : analysis.issues.joined(separator: " ")
            )
        )

        // 3. Profile checksum.
        let digestValid = !profileDigest.isEmpty && profileDigest == computedDigest
        checks.append(
            AEVerificationCheck(
                id: "profileChecksum",
                title: "Profile checksum",
                passed: requirements.requiresProfileChecksum ? digestValid : true,
                wasEvaluated: requirements.requiresProfileChecksum,
                isRequired: requirements.requiresProfileChecksum,
                detail: digestValid ? "SHA-256 digest matches the profile body." : "Profile digest is missing or does not match."
            )
        )

        // 4. Transition metadata.
        checks.append(
            AEVerificationCheck(
                id: "transitionMetadata",
                title: "Transition metadata",
                passed: requirements.requiresTransitionMetadata ? transitionReady : true,
                wasEvaluated: requirements.requiresTransitionMetadata,
                isRequired: requirements.requiresTransitionMetadata,
                detail: transitionReady
                    ? "Beat grid and downbeats are available for Transition Studio."
                    : "No confident beat grid/downbeat data."
            )
        )

        // 5. Container (optional; sidecar-first policy keeps this false).
        checks.append(
            AEVerificationCheck(
                id: "nativeContainer",
                title: "Native container",
                passed: requirements.requiresContainer ? containerPresent : true,
                wasEvaluated: requirements.requiresContainer,
                isRequired: requirements.requiresContainer,
                detail: containerPresent ? "A native .ae container is present." : "Using the metadata sidecar (no native container)."
            )
        )

        let required = checks.filter(\.isRequired)
        let passedRequired = required.allSatisfy { $0.passed && $0.wasEvaluated }

        if passedRequired {
            return AEVerificationResult(
                checks: checks,
                passedRequired: true,
                state: .optimized,
                policyAllowsPartial: policyAllowsPartial
            )
        }

        let integrityPassed = checks.first { $0.id == "integrity" }?.passed ?? false
        let checksumPassed = checks.first { $0.id == "profileChecksum" }?.passed ?? false

        if policyAllowsPartial, integrityPassed, checksumPassed {
            let reasons = required.filter { !$0.passed || !$0.wasEvaluated }.map(\.title)
            return AEVerificationResult(
                checks: checks,
                passedRequired: false,
                state: .partiallySupported(reason: "Verified subset only: \(reasons.joined(separator: ", ")) missing."),
                policyAllowsPartial: true
            )
        }

        let reason = required.filter { !$0.passed || !$0.wasEvaluated }.map { "\($0.title): \($0.detail)" }.joined(separator: " ")
        return AEVerificationResult(
            checks: checks,
            passedRequired: false,
            state: .failed(reason: reason.isEmpty ? "Required verification did not run." : reason),
            policyAllowsPartial: policyAllowsPartial
        )
    }

    // MARK: Checks

    private static func integrityIssues(_ provenance: AESourceProvenance) -> [String] {
        var issues: [String] = []
        if provenance.sampleRate < 8_000 || provenance.sampleRate > AELimits.maximumSampleRate {
            issues.append("Sample rate \(provenance.sampleRate) Hz is outside the supported range.")
        }
        if provenance.channelCount < 1 || provenance.channelCount > AELimits.maximumChannels {
            issues.append("Channel count \(provenance.channelCount) is outside the supported range.")
        }
        if provenance.sourceDigest.isEmpty {
            issues.append("No source content digest was computed.")
        }
        if provenance.sourceCodec.isEmpty {
            issues.append("Source codec is unknown.")
        }
        return issues
    }

    private static func analysisIssues(
        metrics: AEAnalysisMetrics?,
        mode: AEProcessingMode
    ) -> (issues: [String], hasMetrics: Bool) {
        guard let metrics else {
            return (["No analysis record is available."], false)
        }
        var issues: [String] = []
        if let lufs = metrics.integratedLUFS {
            if !lufs.isFinite || lufs < -70 || lufs > 3 {
                issues.append("Integrated loudness \(lufs) LUFS is not finite or in range.")
            }
        } else if mode != .originalAudio {
            issues.append("Integrated loudness was not measured.")
        }
        if let peak = metrics.truePeakDBTP {
            if !peak.isFinite || peak < -60 || peak > 12 {
                issues.append("True peak \(peak) dBTP is not finite or in range.")
            }
        } else if mode != .originalAudio {
            issues.append("True peak was not measured.")
        }
        if let lra = metrics.loudnessRangeLU, !lra.isFinite || lra < 0 || lra > 60 {
            issues.append("Loudness range \(lra) LU is not in range.")
        }
        return (issues, true)
    }
}
