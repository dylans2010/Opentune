import Foundation

/// Exportable diagnostics snapshot. Identifiers are masked and no user data,
/// listening history or account information is included.
public struct AKAdDiagnosticsSnapshot: Codable, Sendable, Equatable {
    public var generatedAt: Date
    public var environment: AKAdEnvironment
    public var isEnabled: Bool
    public var isEmergencyKillSwitchActive: Bool
    public var frequencyPreset: AKAdFrequencyPreset
    public var frequencyIntensity: Int
    public var effectiveRules: AKAdFrequencyRules
    public var providerPreference: AKAdProviderPreference
    public var activeProviderID: String?
    public var providerStatuses: [AKAdProviderStatus]
    public var statistics: AKAdStatisticsSnapshot
    public var session: AKAdSession
    public var eligibilityContext: AKAdEligibilityContext
    public var eligibilityDecision: AKAdEligibilityDecision
    public var suppressionReason: AKAdSuppressionReason?
    public var privacySummary: String
    public var events: [AKAdAnalyticsEvent]
    public var debugOverridesActive: Bool
    public var notes: [String]

    public init(
        generatedAt: Date = Date(),
        environment: AKAdEnvironment,
        isEnabled: Bool,
        isEmergencyKillSwitchActive: Bool,
        frequencyPreset: AKAdFrequencyPreset,
        frequencyIntensity: Int,
        effectiveRules: AKAdFrequencyRules,
        providerPreference: AKAdProviderPreference,
        activeProviderID: String?,
        providerStatuses: [AKAdProviderStatus],
        statistics: AKAdStatisticsSnapshot,
        session: AKAdSession,
        eligibilityContext: AKAdEligibilityContext,
        eligibilityDecision: AKAdEligibilityDecision,
        suppressionReason: AKAdSuppressionReason?,
        privacySummary: String,
        events: [AKAdAnalyticsEvent],
        debugOverridesActive: Bool,
        notes: [String]
    ) {
        self.generatedAt = generatedAt
        self.environment = environment
        self.isEnabled = isEnabled
        self.isEmergencyKillSwitchActive = isEmergencyKillSwitchActive
        self.frequencyPreset = frequencyPreset
        self.frequencyIntensity = frequencyIntensity
        self.effectiveRules = effectiveRules
        self.providerPreference = providerPreference
        self.activeProviderID = activeProviderID
        self.providerStatuses = providerStatuses
        self.statistics = statistics
        self.session = session
        self.eligibilityContext = eligibilityContext
        self.eligibilityDecision = eligibilityDecision
        self.suppressionReason = suppressionReason
        self.privacySummary = privacySummary
        self.events = events
        self.debugOverridesActive = debugOverridesActive
        self.notes = notes
    }
}

/// Builds privacy-safe diagnostic exports and keeps a short bounded log of
/// fixed-vocabulary entries. Never logs sensitive identifiers.
public actor AKAdDiagnosticsManager {
    private var entries: [String] = []
    private let maximumEntries = 200

    public init() {}

    public func log(_ message: String, at date: Date = Date()) {
        let stamp = ISO8601DateFormatter().string(from: date)
        entries.append("[\(stamp)] \(message)")
        if entries.count > maximumEntries {
            entries.removeFirst(entries.count - maximumEntries)
        }
    }

    public func logEntries() -> [String] {
        entries
    }

    public func clearLog() {
        entries.removeAll()
    }

    public func exportData(_ snapshot: AKAdDiagnosticsSnapshot) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(snapshot)
    }

    public func exportString(_ snapshot: AKAdDiagnosticsSnapshot) throws -> String {
        let data = try exportData(snapshot)
        return String(decoding: data, as: UTF8.self)
    }
}
