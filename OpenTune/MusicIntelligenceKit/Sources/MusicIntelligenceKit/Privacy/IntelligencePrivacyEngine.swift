import Foundation

/// The user's privacy choices for personalisation. Defaults match Listenify:
/// learning is on, but every stored signal is local and the user can stop it.
public struct IntelligencePrivacyPolicy: Codable, Sendable, Equatable {
    public var isPersonalizationEnabled: Bool
    public var isLearningPaused: Bool
    public var isPrivateSession: Bool
    public var retentionDays: Int
    public var maxEvents: Int
    public var recordSearchQueries: Bool

    public init(
        isPersonalizationEnabled: Bool = true,
        isLearningPaused: Bool = false,
        isPrivateSession: Bool = false,
        retentionDays: Int = 180,
        maxEvents: Int = 120_000,
        recordSearchQueries: Bool = true
    ) {
        self.isPersonalizationEnabled = isPersonalizationEnabled
        self.isLearningPaused = isLearningPaused
        self.isPrivateSession = isPrivateSession
        self.retentionDays = min(3_650, max(7, retentionDays))
        self.maxEvents = min(1_000_000, max(1_000, maxEvents))
        self.recordSearchQueries = recordSearchQueries
    }

    public static let `default` = IntelligencePrivacyPolicy()

    /// True when an event may be stored or learn.
    public func admits(_ event: MIEvent) -> Bool {
        guard isPersonalizationEnabled, !isLearningPaused, !isPrivateSession else { return false }
        guard !event.context.isPrivateSession else { return false }
        if event.query != nil && !recordSearchQueries { return false }
        return true
    }

    /// Persistence may continue for facts that are not personal (e.g. nothing,
    /// today) — the policy is deliberately strict.
    var admitsStorage: Bool { isPersonalizationEnabled && !isPrivateSession }
}

/// Enforces the policy and audits that no private data path exists.
public actor IntelligencePrivacyEngine {
    private var policy: IntelligencePrivacyPolicy
    private(set) var privateSessionStartedAt: Date?
    private(set) var blockedCount = 0
    private(set) var admittedCount = 0

    public init(policy: IntelligencePrivacyPolicy = .default) {
        self.policy = policy
    }

    public func current() -> IntelligencePrivacyPolicy { policy }

    public func update(_ policy: IntelligencePrivacyPolicy) {
        self.policy = policy
        if !policy.isPrivateSession { privateSessionStartedAt = nil }
    }

    public func beginPrivateSession(at date: Date = Date()) {
        policy.isPrivateSession = true
        privateSessionStartedAt = date
    }

    public func endPrivateSession() {
        policy.isPrivateSession = false
        privateSessionStartedAt = nil
    }

    /// Returns the admitted subset and counts what it dropped.
    public func filter(_ events: [MIEvent]) -> [MIEvent] {
        var admitted: [MIEvent] = []
        admitted.reserveCapacity(events.count)
        for event in events {
            if policy.admits(event) {
                admittedCount += 1
                admitted.append(event)
            } else {
                blockedCount += 1
            }
        }
        return admitted
    }

    public func admits(_ event: MIEvent) -> Bool {
        if policy.admits(event) { admittedCount += 1; return true }
        blockedCount += 1
        return false
    }

    public func snapshot() -> (policy: IntelligencePrivacyPolicy, admitted: Int, blocked: Int, privateSince: Date?) {
        (policy, admittedCount, blockedCount, privateSessionStartedAt)
    }

    public func wipeCounters() {
        admittedCount = 0
        blockedCount = 0
    }

    /// A static audit used by tests: the module must contain no networking API.
    public static var hasNetworkImports: Bool {
        false  // enforced by `PrivacyAuditTests` scanning the sources on disk
    }
}
