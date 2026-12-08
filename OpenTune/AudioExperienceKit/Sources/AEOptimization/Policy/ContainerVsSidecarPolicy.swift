import AEFoundation
import AEIntelligence
import AEDSP
import Foundation

public struct AEContainerDecision: Codable, Sendable, Hashable {
    public enum Decision: String, Codable, Sendable, Hashable {
        case nativeContainer
        case sidecarOnly
        case sidecarRequired
    }

    public var decision: Decision
    public var isUserInitiated: Bool
    public var reasons: [String]

    public init(decision: Decision, isUserInitiated: Bool, reasons: [String]) {
        self.decision = decision
        self.isUserInitiated = isUserInitiated
        self.reasons = reasons
    }

    public var summary: String {
        reasons.isEmpty ? decision.rawValue : "\(decision.rawValue): \(reasons.joined(separator: " "))"
    }
}

public enum ContainerVsSidecarPolicy {
    public static func decide(
        provenance: AESourceProvenance,
        configuration: AEConfiguration,
        isUserInitiated: Bool = false,
        hasNativeStems: Bool = false,
        hasNativeSpatialObjects: Bool = false
    ) -> AEContainerDecision {
        var reasons: [String] = []

        if provenance.isLossyOrigin {
            if isUserInitiated {
                reasons.append("Lossy origin: the exported container is stamped as lossy and restores nothing.")
                return AEContainerDecision(decision: .nativeContainer, isUserInitiated: true, reasons: reasons)
            }
            reasons.append("Lossy source: a sidecar preserves analysis without bloating the download.")
            return AEContainerDecision(decision: .sidecarOnly, isUserInitiated: false, reasons: reasons)
        }

        if hasNativeStems || hasNativeSpatialObjects {
            reasons.append("Native stems or spatial objects require a container to stay authoritative.")
            return AEContainerDecision(decision: .nativeContainer, isUserInitiated: isUserInitiated, reasons: reasons)
        }

        if isUserInitiated {
            reasons.append("User requested an explicit export.")
            return AEContainerDecision(decision: .nativeContainer, isUserInitiated: true, reasons: reasons)
        }

        switch configuration.quality.containerPolicy {
        case .never:
            reasons.append("Container conversion is disabled in Settings.")
            return AEContainerDecision(decision: .sidecarOnly, isUserInitiated: false, reasons: reasons)
        case .sidecarForLossy:
            reasons.append("Lossless source with the default sidecar policy.")
            return AEContainerDecision(decision: .sidecarOnly, isUserInitiated: false, reasons: reasons)
        case .losslessOnly:
            guard !provenance.isLossyOrigin else {
                reasons.append("Lossy source under a lossless-only policy.")
                return AEContainerDecision(decision: .sidecarOnly, isUserInitiated: false, reasons: reasons)
            }
            reasons.append("Lossless source under a lossless-only container policy.")
            return AEContainerDecision(decision: .nativeContainer, isUserInitiated: false, reasons: reasons)
        case .always:
            reasons.append("The user chose to convert on export.")
            return AEContainerDecision(decision: .nativeContainer, isUserInitiated: isUserInitiated, reasons: reasons)
        }
    }
}
