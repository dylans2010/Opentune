#if os(iOS)
import Foundation

@MainActor
enum SearchPerformanceBridge {
    private static var observation: PerformanceObservation?
    private static var audioProbe: (@MainActor () -> Bool)?
    private static var isIndexing = false

    static var isStarted: Bool { observation != nil }

    static func start(
        isAudioPlaying: @escaping @MainActor () -> Bool,
        reclaim: @escaping @Sendable (_ aggressive: Bool) async -> Void
    ) {
        guard observation == nil else { return }
        audioProbe = isAudioPlaying
        let system = AppPerformanceSystem.shared
        observation = system.coordinator.observe { _, state in
            push(state)
        }
        system.memoryResources.register("SearchKit.speculative", tier: .speculativeWork) {
            await reclaim(false)
        }
        system.memoryResources.register("SearchKit.derived", tier: .derivedData) {
            await reclaim(true)
        }
        push(system.coordinator.state)
    }

    static func audioPlaybackDidChange() {
        guard observation != nil else { return }
        push(AppPerformanceSystem.shared.coordinator.state)
    }

    static func indexingDidChange(_ indexing: Bool) {
        guard isIndexing != indexing else { return }
        isIndexing = indexing
        guard observation != nil else { return }
        push(AppPerformanceSystem.shared.coordinator.state)
    }

    static func inputs(for state: PerformanceState, isAudioPlaying: Bool, isIndexing: Bool) -> SearchWorkloadInputs {
        SearchWorkloadInputs(
            thermalLevel: state.thermal.rawValue,
            isLowPowerMode: state.isLowPowerMode || state.battery.isLow,
            memoryPressure: state.memoryPressure.rawValue,
            isForeground: state.isForeground,
            isAudioPlaying: isAudioPlaying,
            isNetworkConstrained: state.network.isConstrained || state.network.isExpensive,
            isIndexing: isIndexing
        )
    }

    private static func push(_ state: PerformanceState) {
        let playing = state.isPlaying || state.isPlaybackStarting || (audioProbe?() ?? false)
        SearchWorkloadGovernor.shared.update(inputs(for: state, isAudioPlaying: playing, isIndexing: isIndexing))
    }
}
#endif
