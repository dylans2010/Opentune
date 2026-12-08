import Foundation
import AEFoundation
import AEOptimization

public actor GracefulQualityShedder {
    private var plan: AEDSPQualityPlan
    private var lastStepTime: Date = .distantPast
    private let minimumStepInterval: TimeInterval

    public init(initialPlan: AEDSPQualityPlan = QualitySheddingPolicy.fullQuality, minimumStepInterval: TimeInterval = 2) {
        self.plan = initialPlan
        self.minimumStepInterval = minimumStepInterval
    }

    public var currentPlan: AEDSPQualityPlan { plan }

    public func evaluate(_ telemetry: AERealtimeTelemetry) -> AEDSPQualityPlan {
        let pressure = AEResourcePressure.from(
            renderFraction95th: telemetry.peakFraction,
            underruns: telemetry.underrunCount
        )
        guard pressure >= .high else { return plan }
        guard Date().timeIntervalSince(lastStepTime) >= minimumStepInterval else { return plan }
        let next = QualitySheddingPolicy.stepDown(from: plan)
        if next.shedLevel != plan.shedLevel {
            plan = next
            lastStepTime = Date()
        }
        return plan
    }

    public func considerRestoring(_ telemetry: AERealtimeTelemetry) {
        guard telemetry.peakFraction < 0.35, telemetry.underrunCount == 0 else { return }
        guard Date().timeIntervalSince(lastStepTime) >= max(10, minimumStepInterval) else { return }
        plan = QualitySheddingPolicy.fullQuality
        lastStepTime = Date()
    }

    public func reset() {
        plan = QualitySheddingPolicy.fullQuality
        lastStepTime = .distantPast
    }
}
