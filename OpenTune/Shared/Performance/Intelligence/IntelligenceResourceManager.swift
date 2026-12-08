import Foundation

enum IntelligenceFeature: String, CaseIterable, Sendable {
    case recommendations
    case smartShuffle
    case musicMemory
    case libraryIntelligence
    case dj
    case rediscover
    case moodStations
    case listeningStatistics
    case intelligentDownloads
    case lyricTranslation
    case audioExperience
    case transitions
    case sing
    case haptics
    case playlistSuggestions
    case spotlightIndexing
    case cacheWarmup
}

enum IntelligenceWorkKind: Sendable {
    case interactive
    case eventDriven
    case bulk

    var priority: WorkloadPriority {
        switch self {
        case .interactive: .normal
        case .eventDriven: .low
        case .bulk: .discretionary
        }
    }
}

enum IntelligenceWorkOutcome: Equatable, Sendable {
    case completed
    case skippedUnchanged
    case coalesced
    case deferred
    case cancelled
}

struct IntelligenceWorkStatistics: Equatable, Sendable {
    var completed = 0
    var skippedUnchanged = 0
    var coalesced = 0
    var deferred = 0
}

protocol IntelligenceSignatureStore: AnyObject, Sendable {
    func loadSignatures() -> [String: String]
    func saveSignatures(_ signatures: [String: String])
}

final class DefaultsIntelligenceSignatureStore: IntelligenceSignatureStore {
    private let defaults: UserDefaults
    private let key: String

    init(defaults: UserDefaults = .standard, key: String = "performance.intelligence.signatures") {
        self.defaults = defaults
        self.key = key
    }

    func loadSignatures() -> [String: String] {
        defaults.dictionary(forKey: key) as? [String: String] ?? [:]
    }

    func saveSignatures(_ signatures: [String: String]) {
        defaults.set(signatures, forKey: key)
    }
}

@MainActor
final class IntelligenceResourceManager {
    static let signatureLimit = 64

    private let coordinator: PerformanceCoordinator
    private let scheduler: IntelligentTaskScheduler
    private let store: (any IntelligenceSignatureStore)?
    private var signatures: [String: String]
    private var signatureOrder: [String]
    private var inFlight: Set<String> = []
    private(set) var statistics: [IntelligenceFeature: IntelligenceWorkStatistics] = [:]

    init(coordinator: PerformanceCoordinator, scheduler: IntelligentTaskScheduler, store: (any IntelligenceSignatureStore)? = nil) {
        self.coordinator = coordinator
        self.scheduler = scheduler
        self.store = store
        signatures = store?.loadSignatures() ?? [:]
        signatureOrder = signatures.keys.sorted()
    }

    func isAdmitted(_ kind: IntelligenceWorkKind) -> Bool {
        let policy = coordinator.policy
        switch kind {
        case .interactive: return policy.admits(.normal)
        case .eventDriven: return policy.admits(.low) && policy.intelligenceConcurrency > 0
        case .bulk: return policy.allowsDiscretionaryIntelligence
        }
    }

    func isUnchanged(key: String, signature: String) -> Bool {
        signatures[key] == signature
    }

    func invalidate(key: String) {
        guard signatures.removeValue(forKey: key) != nil else { return }
        signatureOrder.removeAll { $0 == key }
        store?.saveSignatures(signatures)
    }

    @discardableResult
    func perform(
        _ feature: IntelligenceFeature,
        key: String,
        kind: IntelligenceWorkKind,
        signature: String? = nil,
        waitsForAdmission: Bool = true,
        operation: @escaping @Sendable () async -> Bool
    ) async -> IntelligenceWorkOutcome {
        let workKey = "\(feature.rawValue).\(key)"
        if let signature, signatures[workKey] == signature {
            statistics[feature, default: .init()].skippedUnchanged += 1
            return .skippedUnchanged
        }
        guard inFlight.insert(workKey).inserted else {
            statistics[feature, default: .init()].coalesced += 1
            return .coalesced
        }
        defer {
            inFlight.remove(workKey)
            publishActive()
        }
        if !waitsForAdmission, !isAdmitted(kind) {
            statistics[feature, default: .init()].deferred += 1
            return .deferred
        }
        publishActive()
        do {
            let succeeded = try await scheduler.run(priority: kind.priority) { await operation() }
            if succeeded, let signature { remember(signature, for: workKey) }
            statistics[feature, default: .init()].completed += 1
            return .completed
        } catch is CancellationError {
            return .cancelled
        } catch {
            statistics[feature, default: .init()].deferred += 1
            return .deferred
        }
    }

    private func remember(_ signature: String, for key: String) {
        signatures[key] = signature
        signatureOrder.removeAll { $0 == key }
        signatureOrder.append(key)
        while signatureOrder.count > Self.signatureLimit {
            signatures[signatureOrder.removeFirst()] = nil
        }
        store?.saveSignatures(signatures)
    }

    private func publishActive() {
        let count = inFlight.count
        if coordinator.state.context.activeIntelligenceWorkloads != count {
            coordinator.update { $0.context.activeIntelligenceWorkloads = count }
        }
    }
}
