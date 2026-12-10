import Foundation

public enum SessionDriftReason: String, Codable, Hashable, Sendable {
    case missingAnchor
    case missingSession
    case sessionMismatch
    case missingOrigin
    case missingOriginSession
    case originKindMismatch
    case originSessionMismatch
    case missingOriginTrack
    case originTrackMismatch
}

public struct SessionDriftAssessment: Hashable, Sendable {
    public var allowsAutomaticContinuation: Bool
    public var driftRisk: Double
    public var reasons: [SessionDriftReason]

    public init(
        allowsAutomaticContinuation: Bool,
        driftRisk: Double,
        reasons: [SessionDriftReason]
    ) {
        self.allowsAutomaticContinuation = allowsAutomaticContinuation
        self.driftRisk = driftRisk.isFinite ? AffinityMath.clamp(driftRisk, 0, 1) : 1
        self.reasons = reasons
    }
}

public enum SessionDriftPreventionEngine {
    public static func assess(_ request: RecommendationRequest) -> SessionDriftAssessment {
        guard SearchOriginIntelligence.isSearchOrigin(request) else {
            return SessionDriftAssessment(
                allowsAutomaticContinuation: true,
                driftRisk: 0,
                reasons: []
            )
        }

        var reasons: [SessionDriftReason] = []
        let storedAnchor = request.context.searchAnchor
        if storedAnchor == nil { reasons.append(.missingAnchor) }
        if request.context.sessionID == nil { reasons.append(.missingSession) }

        if let anchor = storedAnchor {
            if let sessionID = request.context.sessionID {
                if sessionID != anchor.sessionID { reasons.append(.sessionMismatch) }
            }
            guard let origin = request.context.playbackOrigin else {
                reasons.append(.missingOrigin)
                return SessionDriftAssessment(
                    allowsAutomaticContinuation: false,
                    driftRisk: 1,
                    reasons: reasons
                )
            }
            if origin.kind != .search && origin.kind != .siri { reasons.append(.originKindMismatch) }
            guard let originSession = origin.sessionID else {
                reasons.append(.missingOriginSession)
                return SessionDriftAssessment(
                    allowsAutomaticContinuation: false,
                    driftRisk: 1,
                    reasons: reasons
                )
            }
            if originSession != anchor.sessionID {
                reasons.append(.originSessionMismatch)
            }
            if let selectedTrackID = origin.identifier {
                if selectedTrackID != anchor.item.id { reasons.append(.originTrackMismatch) }
            } else {
                reasons.append(.missingOriginTrack)
            }
        }

        let hardFailure = storedAnchor == nil
            || request.context.sessionID == nil
            || !reasons.isEmpty
        return SessionDriftAssessment(
            allowsAutomaticContinuation: !hardFailure,
            driftRisk: hardFailure ? 1 : 0,
            reasons: reasons
        )
    }
}
