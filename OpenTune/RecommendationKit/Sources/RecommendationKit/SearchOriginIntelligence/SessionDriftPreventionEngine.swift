import Foundation

public enum SessionDriftReason: String, Codable, Hashable, Sendable {
    case missingAnchor
    case missingSession
    case sessionMismatch
    case originKindMismatch
    case originSessionMismatch
}

public struct SessionDriftAssessment: Hashable, Sendable {
    public var allowsAutomaticContinuation: Bool
    public var driftRisk: Double
    public var reasons: [SessionDriftReason]
    public var usesRecoveredAnchor: Bool

    public init(
        allowsAutomaticContinuation: Bool,
        driftRisk: Double,
        reasons: [SessionDriftReason],
        usesRecoveredAnchor: Bool
    ) {
        self.allowsAutomaticContinuation = allowsAutomaticContinuation
        self.driftRisk = driftRisk.isFinite ? AffinityMath.clamp(driftRisk, 0, 1) : 1
        self.reasons = reasons
        self.usesRecoveredAnchor = usesRecoveredAnchor
    }
}

public enum SessionDriftPreventionEngine {
    public static func assess(_ request: RecommendationRequest) -> SessionDriftAssessment {
        guard SearchOriginIntelligence.isSearchOrigin(request) else {
            return SessionDriftAssessment(
                allowsAutomaticContinuation: true,
                driftRisk: 0,
                reasons: [],
                usesRecoveredAnchor: false
            )
        }

        var reasons: [SessionDriftReason] = []
        let storedAnchor = request.context.searchAnchor
        if storedAnchor == nil { reasons.append(.missingAnchor) }
        if request.context.sessionID == nil { reasons.append(.missingSession) }

        if let anchor = storedAnchor {
            if let sessionID = request.context.sessionID, sessionID != anchor.sessionID {
                reasons.append(.sessionMismatch)
            }
            if let origin = request.context.playbackOrigin {
                if origin.kind != .search && origin.kind != .siri { reasons.append(.originKindMismatch) }
                if let originSession = origin.sessionID, originSession != anchor.sessionID {
                    reasons.append(.originSessionMismatch)
                }
            }
        }

        let recovered = storedAnchor == nil && request.seedItem != nil
        let hardFailure = reasons.contains(.sessionMismatch)
            || reasons.contains(.originKindMismatch)
            || reasons.contains(.originSessionMismatch)
            || (storedAnchor == nil && !recovered)
        let risk = hardFailure ? 1 : (recovered ? 0.4 : (reasons.isEmpty ? 0 : 0.25))
        return SessionDriftAssessment(
            allowsAutomaticContinuation: !hardFailure,
            driftRisk: risk,
            reasons: reasons,
            usesRecoveredAnchor: recovered
        )
    }
}
