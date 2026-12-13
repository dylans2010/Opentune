import Foundation

/// Battery and thermal inputs for scheduling decisions.
struct SearchBatteryState: Hashable, Sendable {
    /// Charge in 0...1, nil when the level cannot be read.
    var chargeLevel: Double?
    var isCharging: Bool
    var isLowPowerMode: Bool
    /// Same 0...3 scale as `SearchWorkloadInputs.thermalLevel`.
    var thermalLevel: Int

    init(chargeLevel: Double? = nil, isCharging: Bool = false, isLowPowerMode: Bool = false, thermalLevel: Int = 0) {
        self.chargeLevel = chargeLevel.map { min(max($0, 0), 1) }
        self.isCharging = isCharging
        self.isLowPowerMode = isLowPowerMode
        self.thermalLevel = min(max(thermalLevel, 0), 3)
    }
}

enum SearchSchedulingHint: String, Hashable, Sendable, CaseIterable {
    /// Run everything, including speculative work.
    case unrestricted
    /// Serve from cache first; remote fan-out still allowed.
    case preferCache
    /// Hold speculative work (prewarm, prefetch); interactive work continues.
    case deferSpeculative
    /// Interactive path only — no remote fan-out, minimal index work.
    case minimumWork
}

/// Concrete knobs the scheduler derives from a `SearchSchedulingHint`.
struct SearchBatteryGuidance: Hashable, Sendable {
    var hint: SearchSchedulingHint
    /// Multiplier applied on top of the configured debounce interval.
    var debounceStretch: Double
    var allowsPrewarm: Bool
    var allowsArtworkPrefetch: Bool
    var maximumRemoteConcurrency: Int

    static let unrestricted = SearchBatteryGuidance(
        hint: .unrestricted, debounceStretch: 1.0, allowsPrewarm: true,
        allowsArtworkPrefetch: true, maximumRemoteConcurrency: 3
    )
    static let preferCache = SearchBatteryGuidance(
        hint: .preferCache, debounceStretch: 1.15, allowsPrewarm: true,
        allowsArtworkPrefetch: false, maximumRemoteConcurrency: 2
    )
    static let deferSpeculative = SearchBatteryGuidance(
        hint: .deferSpeculative, debounceStretch: 1.4, allowsPrewarm: false,
        allowsArtworkPrefetch: false, maximumRemoteConcurrency: 2
    )
    static let minimumWork = SearchBatteryGuidance(
        hint: .minimumWork, debounceStretch: 1.8, allowsPrewarm: false,
        allowsArtworkPrefetch: false, maximumRemoteConcurrency: 1
    )
}

/// Battery-aware scheduling hints for search work.
enum SearchBatteryHints {
    static func guidance(for state: SearchBatteryState) -> SearchBatteryGuidance {
        let charge = state.chargeLevel ?? 1
        if state.thermalLevel >= 3 { return .minimumWork }
        if state.isCharging && state.thermalLevel <= 1 { return .unrestricted }
        if state.isLowPowerMode {
            return charge < 0.15 ? .minimumWork : .deferSpeculative
        }
        if charge < 0.1 { return .minimumWork }
        if charge < 0.25 || state.thermalLevel == 2 { return .deferSpeculative }
        if charge < 0.4 || state.thermalLevel == 1 { return .preferCache }
        return .unrestricted
    }
}
