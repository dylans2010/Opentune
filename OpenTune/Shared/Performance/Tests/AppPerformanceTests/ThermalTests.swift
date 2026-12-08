import Foundation
import Testing
@testable import AppPerformance

@Suite struct ThermalTests {
    @Test func escalationIsImmediate() {
        var governor = ThermalGovernor(now: 0)
        #expect(governor.ingest(.serious, now: 1) == .serious)
        #expect(governor.ingest(.critical, now: 2) == .critical)
        #expect(governor.trend == .rising)
    }

    @Test func recoveryWaitsForCooldownAndStepsOneLevelAtATime() {
        var governor = ThermalGovernor(now: 0)
        governor.ingest(.critical, now: 10)
        #expect(governor.ingest(.nominal, now: 20) == .critical)
        #expect(governor.trend == .falling)
        #expect(governor.evaluate(now: 109) == .critical)
        #expect(governor.delayUntilNextRecoveryStep(now: 109) == 1)
        #expect(governor.evaluate(now: 110) == .serious)
        #expect(governor.evaluate(now: 169) == .serious)
        #expect(governor.evaluate(now: 170) == .fair)
        #expect(governor.evaluate(now: 199) == .fair)
        #expect(governor.evaluate(now: 200) == .nominal)
        #expect(governor.delayUntilNextRecoveryStep(now: 200) == nil)
    }

    @Test func recoveryStopsAtTheReportedLevel() {
        var governor = ThermalGovernor(now: 0)
        governor.ingest(.serious, now: 0)
        governor.ingest(.fair, now: 10)
        #expect(governor.evaluate(now: 70) == .fair)
        #expect(governor.evaluate(now: 10_000) == .fair)
        #expect(governor.delayUntilNextRecoveryStep(now: 10_000) == nil)
    }

    @Test func reEscalationDuringCooldownCancelsRecovery() {
        var governor = ThermalGovernor(now: 0)
        governor.ingest(.serious, now: 0)
        governor.ingest(.nominal, now: 10)
        governor.ingest(.serious, now: 40)
        #expect(governor.evaluate(now: 75) == .serious)
        governor.ingest(.nominal, now: 80)
        #expect(governor.evaluate(now: 139) == .serious)
    }

    @Test func flappingDoublesTheCooldown() {
        var governor = ThermalGovernor(now: 0)
        governor.ingest(.serious, now: 0)
        governor.ingest(.fair, now: 5)
        governor.ingest(.serious, now: 10)
        governor.ingest(.fair, now: 15)
        #expect(governor.evaluate(now: 15 + 60) == .serious)
        #expect(governor.evaluate(now: 15 + 119) == .serious)
        #expect(governor.evaluate(now: 15 + 120) == .fair)
    }

    @Test func historyIsBounded() {
        var configuration = PerformanceConfiguration.standard
        configuration.thermalHistoryLimit = 8
        var governor = ThermalGovernor(configuration: configuration, now: 0)
        for step in 0..<200 {
            governor.ingest(step.isMultiple(of: 2) ? .fair : .nominal, now: TimeInterval(step))
        }
        #expect(governor.transitions.count == 8)
    }

    @MainActor @Test func systemPublishesEffectiveLevelWithHysteresis() {
        let clock = ManualClock()
        let coordinator = PerformanceCoordinator(initialState: makeState())
        let source = ThermalSource()
        let system = ThermalManagementSystem(coordinator: coordinator, clock: clock) { source.state }
        var changes: [ThermalLevel] = []
        system.onLevelChange = { _, current, _ in changes.append(current) }

        source.state = .serious
        system.thermalStateDidChange()
        #expect(coordinator.policy.profile == .thermalProtection)

        source.state = .nominal
        system.thermalStateDidChange()
        #expect(coordinator.state.thermal == .serious)
        #expect(coordinator.state.thermalTrend == .falling)
        #expect(!coordinator.policy.allowsBulkTranslation)

        clock.advance(61)
        system.evaluateRecovery()
        #expect(coordinator.state.thermal == .fair)
        #expect(coordinator.policy.allowsBulkTranslation)
        #expect(coordinator.policy.intelligenceConcurrency == 1)

        clock.advance(31)
        system.evaluateRecovery()
        #expect(coordinator.state.thermal == .nominal)
        #expect(changes == [.serious, .fair, .nominal])
    }

    @Test func unknownFutureThermalStatesAreTreatedConservatively() {
        #expect(ThermalLevel(.nominal) == .nominal)
        #expect(ThermalLevel(.critical) == .critical)
        #expect(ThermalLevel.nominal.lower == .nominal)
    }
}

@MainActor
final class ThermalSource {
    var state = ProcessInfo.ThermalState.nominal
}
