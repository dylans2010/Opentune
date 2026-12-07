import AEFoundation
import AEIntelligence
import AEDSP
import Foundation

/// The deterministic quality ladder used when the render thread approaches its budget.
///
/// Shedding is strictly ordered and never changes in the middle of a quantum. Level 0 is full
/// quality; each step removes optional work before any audible failure can occur.
public enum AEResourcePressure: Int, Codable, Sendable, CaseIterable, Comparable, Hashable {
    case nominal = 0
    case elevated = 1
    case serious = 2
    case critical = 3

    public static func < (lhs: AEResourcePressure, rhs: AEResourcePressure) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// The processing complexity that is allowed at a given shed level.
public struct AEDSPQualityPlan: Codable, Sendable, Hashable {
    /// 0 = full quality; 1...4 follow the documented ladder.
    public var shedLevel: Int
    public var oversamplingFactor: Int
    public var isLinearPhaseEQ: Bool
    public var hoaOrder: Int
    public var isAcousticRoomEnabled: Bool
    public var isStereoImmersiveEnabled: Bool
    /// When true nothing but gain staging is allowed on the path.
    public var isStereoSafePassthrough: Bool
    public var reasons: [String]

    public init(
        shedLevel: Int,
        oversamplingFactor: Int,
        isLinearPhaseEQ: Bool,
        hoaOrder: Int,
        isAcousticRoomEnabled: Bool,
        isStereoImmersiveEnabled: Bool,
        isStereoSafePassthrough: Bool,
        reasons: [String]
    ) {
        self.shedLevel = shedLevel
        self.oversamplingFactor = oversamplingFactor
        self.isLinearPhaseEQ = isLinearPhaseEQ
        self.hoaOrder = hoaOrder
        self.isAcousticRoomEnabled = isAcousticRoomEnabled
        self.isStereoImmersiveEnabled = isStereoImmersiveEnabled
        self.isStereoSafePassthrough = isStereoSafePassthrough
        self.reasons = reasons
    }

    public var summary: String {
        isStereoSafePassthrough
            ? "Passthrough (level \(shedLevel))"
            : "\(oversamplingFactor)x · \(isLinearPhaseEQ ? "linear" : "minimum") phase · HOA \(hoaOrder)"
    }
}

public enum QualitySheddingPolicy {
    /// Full-quality defaults before any pressure is applied.
    public static let fullQuality = AEDSPQualityPlan(
        shedLevel: 0,
        oversamplingFactor: 4,
        isLinearPhaseEQ: false,
        hoaOrder: 3,
        isAcousticRoomEnabled: true,
        isStereoImmersiveEnabled: true,
        isStereoSafePassthrough: false,
        reasons: []
    )

    /// Steps the ladder. Only expected to be called once per pressure change.
    public static func plan(level requestedLevel: Int) -> AEDSPQualityPlan {
        let level = min(max(requestedLevel, 0), 4)
        var plan = fullQuality
        plan.shedLevel = level
        plan.reasons = []
        switch level {
        case 0:
            return plan
        case 1:
            plan.oversamplingFactor = 2
            plan.isLinearPhaseEQ = false
            plan.reasons.append("Reduced oversampling 4x → 2x and switched to minimum-phase EQ.")
        case 2:
            plan.oversamplingFactor = 2
            plan.isLinearPhaseEQ = false
            plan.hoaOrder = 1
            plan.isAcousticRoomEnabled = false
            plan.reasons.append("Reduced oversampling 4x → 2x and switched to minimum-phase EQ.")
            plan.reasons.append("Lowered HOA 3 → 1 and disabled the acoustic tail.")
        case 3:
            plan.oversamplingFactor = 2
            plan.isLinearPhaseEQ = false
            plan.hoaOrder = 1
            plan.isAcousticRoomEnabled = false
            plan.isStereoImmersiveEnabled = false
            plan.reasons.append("Reduced oversampling 4x → 2x and switched to minimum-phase EQ.")
            plan.reasons.append("Lowered HOA 3 → 1 and disabled the acoustic tail.")
            plan.reasons.append("Disabled the optional stereo-immersive decomposition.")
        default:
            plan.oversamplingFactor = 1
            plan.isLinearPhaseEQ = false
            plan.hoaOrder = 1
            plan.isAcousticRoomEnabled = false
            plan.isStereoImmersiveEnabled = false
            plan.isStereoSafePassthrough = true
            plan.reasons.append("Fell back to clean, gain-staged stereo passthrough.")
        }
        return plan
    }

    public static func plan(pressure: AEResourcePressure) -> AEDSPQualityPlan {
        switch pressure {
        case .nominal: plan(level: 0)
        case .elevated: plan(level: 1)
        case .serious: plan(level: 2)
        case .critical: plan(level: 4)
        }
    }

    /// Applies one more step to an existing plan, never skipping a rung.
    public static func stepDown(from plan: AEDSPQualityPlan) -> AEDSPQualityPlan {
        self.plan(level: plan.shedLevel + 1)
    }

    /// Maps an observed render budget to pressure. Uses the p95 render fraction.
    public static func pressure(renderFraction95th: Double, underruns: Int) -> AEResourcePressure {
        if underruns > 0 || renderFraction95th > 0.9 { return .critical }
        if renderFraction95th > 0.7 { return .serious }
        if renderFraction95th > 0.5 { return .elevated }
        return .nominal
    }
}
