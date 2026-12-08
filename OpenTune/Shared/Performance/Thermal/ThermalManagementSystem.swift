import Foundation

@MainActor
final class ThermalManagementSystem {
    private let coordinator: PerformanceCoordinator
    private let clock: any PerformanceClock
    private let readThermalState: @MainActor () -> ProcessInfo.ThermalState
    private var governor: ThermalGovernor
    private var observer: NSObjectProtocol?
    private var recoveryTask: Task<Void, Never>?
    var onLevelChange: (@MainActor (_ previous: ThermalLevel, _ current: ThermalLevel, _ reported: ThermalLevel) -> Void)?

    init(
        coordinator: PerformanceCoordinator,
        clock: any PerformanceClock = SystemPerformanceClock(),
        readThermalState: @escaping @MainActor () -> ProcessInfo.ThermalState = { ProcessInfo.processInfo.thermalState }
    ) {
        self.coordinator = coordinator
        self.clock = clock
        self.readThermalState = readThermalState
        let initial = ThermalLevel(readThermalState())
        governor = ThermalGovernor(configuration: coordinator.configuration, initial: initial, now: clock.now)
        coordinator.update { $0.thermal = initial }
    }

    var effectiveLevel: ThermalLevel { governor.effective }
    var reportedLevel: ThermalLevel { governor.reported }
    var trend: ThermalTrend { governor.trend }
    var transitions: [ThermalGovernor.Transition] { governor.transitions }

    func start() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.thermalStateDidChange() }
        }
        thermalStateDidChange()
    }

    func thermalStateDidChange() {
        let previous = governor.effective
        governor.ingest(ThermalLevel(readThermalState()), now: clock.now)
        publish(previous: previous)
    }

    func evaluateRecovery() {
        let previous = governor.effective
        governor.evaluate(now: clock.now)
        publish(previous: previous)
    }

    private func publish(previous: ThermalLevel) {
        let effective = governor.effective
        let trend = governor.trend
        coordinator.update {
            $0.thermal = effective
            $0.thermalTrend = trend
        }
        if effective != previous { onLevelChange?(previous, effective, governor.reported) }
        scheduleRecovery()
    }

    private func scheduleRecovery() {
        recoveryTask?.cancel()
        recoveryTask = nil
        guard let delay = governor.delayUntilNextRecoveryStep(now: clock.now) else { return }
        recoveryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay + 0.05))
            guard !Task.isCancelled else { return }
            self?.evaluateRecovery()
        }
    }
}
